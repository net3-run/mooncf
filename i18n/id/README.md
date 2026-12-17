# mooncf

Proyek praktik minimal MoonBit `wasm-gc` dan `workerd` mandiri. Saat ini sudah berhasil menjalankan perutean HTTP, string zero-copy JS String Builtins, `fetch` asinkron via JSPI, dan koneksi TCP `cloudflare:sockets`; setelah dioptimalkan, ukuran `.wasm` menjadi 4.0 KB (1.8 KB setelah kompresi Brotli).

Berangkat dari basis ini, langkah berikutnya proyek adalah mengemas pustaka koneksi asli PostgreSQL (Wire Protocol v3) dan Redis (RESP2 / RESP3) untuk dipakai MoonBit `wasm-gc` berdasarkan `connect()` Cloudflare.

## I. Latar Belakang

Cloudflare Workers beserta runtime sumber terbukanya `workerd` berjalan di V8 Isolates dan memiliki batasan ketat pada ukuran bundle skrip serta waktu cold start. Dalam lingkungan seperti ini, sebelumnya ada tiga hambatan utama dalam mengadopsi bahasa non-JavaScript:

- **Ukuran runtime**: Bahasa dengan garbage collection (misalnya Go) umumnya harus menyertakan runtime dan GC ke dalam `.wasm`, sehingga ukurannya sering mencapai beberapa MB; meskipun ukuran Rust lebih kecil, logika bisnisnya perlu menangani kepemilikan dan perekat `wasm-bindgen`.
- **Overhead pengodean/dekode string**: Wasm tradisional tidak memiliki tipe string bawaan; setiap pertukaran string antara JS dan Wasm memerlukan konversi UTF-8 / UTF-16 serta penyalinan memori di memori linear.
- **Adaptasi I/O asinkron**: Logika edge sangat bergantung pada `fetch` dan koneksi jaringan; Wasm sinkron tradisional tidak dapat langsung menunggu `Promise` JS, sedangkan instrumentasi Asyncify justru memperbesar ukuran hasil build.

MoonBit bersama tiga fitur WebAssembly sekaligus menyelesaikan ketiga masalah tersebut:

- **WasmGC**: Tata letak objek dan garbage collection diserahkan langsung kepada mesin V8 host, tanpa perlu membundel runtime ke dalam `.wasm`.
- **JS String Builtins**: Melalui `wasm:js-string` dan `wasm:js/string-constants`, `String` milik MoonBit dipetakan langsung ke objek string JS di V8, sehingga parameter dan nilai kembali dapat ditransfer tanpa penyalinan.
- **JSPI (JavaScript Promise Integration)**: Melalui `WebAssembly.Suspending` dan `WebAssembly.promising`, V8 menangguhkan dan melanjutkan tumpukan panggilan Wasm, sehingga MoonBit dapat memanggil API asinkron host dengan penulisan sinkron biasa.

Versi awal `workerd` tidak meneruskan opsi kompilasi yang dibutuhkan JS String Builtins saat memuat modul `.wasm` statis, sehingga instansiasi modul dengan `wasm:js-string` gagal. Versi baru `workerd` (versi yang diverifikasi di artikel ini: `workerd@1.20261216.1` / V8 `16.0.141.12`) menambahkan flag kompatibilitas `wasm_esm_integration_builtins` dan juga menyediakan JSPI secara native, sehingga kombinasi ini dapat berjalan penuh baik secara lokal maupun online.

## II. Tujuan

1. Menyediakan templat proyek minimal MoonBit `wasm-gc` + `workerd` yang dapat langsung diurai dan digunakan kembali.
2. Memverifikasi interoperabilitas zero-copy `JS String Builtins` pada ASCII, bahasa Mandarin, dan pasangan surrogate Emoji.
3. Memverifikasi penjembatanan JSPI untuk `fetch` asinkron dan koneksi TCP keluar `cloudflare:sockets`.
4. Memberikan parameter pemangkasan ukuran `moon-wasm-opt`, pengujian otomatis lokal, dan skrip publikasi Cloudflare API sebagai fondasi untuk pengemasan pustaka koneksi PostgreSQL / Redis selanjutnya.

## III. Struktur dan Rantai Alat

### Hubungan Pemanggilan

```mermaid
flowchart TD
    Client["Klien HTTP (curl / peramban)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Perutean HTTP"]
        WasmJS["src/worker/wasm.js — Pembungkus JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — Pengikatan Layanan UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"memanggil fungsi ekspor"| WasmJS
        WasmJS <-->|"String zero-copy (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (penangguhan/pemulihan JSPI)"| Upstream
        Wasm -.->|"env.tcp (penangguhan/pemulihan JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP keluar"| TcpSrv["Layanan TCP (127.0.0.1:19999 / publik)"]
```

`index.js` bertanggung jawab menerima permintaan dan mendistribusikan rute, `wasm.js` bertanggung jawab menginstansiasi `.wasm` dan menjembatani kemampuan asinkron dengan JSPI, sedangkan pemrosesan string dan perakitan hasil berjalan di `_build/mooncf.wasm`.

### Daftar Direktori

**Kode sumber MoonBit (`src/`)**

- `src/moon.pkg`: Konfigurasi paket root, mendeklarasikan tipe `foreign_library` dan opsi penautan `wasm-gc`
- `src/app.mbt`: Mengekspor `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` dan `moon.pkg`, penggabungan string dan analisis Unicode
- `src/fetch/`: `fetch.mbt` dan `moon.pkg`, mengimpor `env.fetch` serta mengembalikan ringkasan respons
- `src/tcp/`: `tcp.mbt` dan `moon.pkg`, mengimpor `env.tcp` dan mengembalikan ringkasan respons TCP

**Lapisan host Worker (`src/worker/`)**

- `src/worker/index.js`: titik masuk `workerd` dan perutean HTTP
- `src/worker/wasm.js`: menginstansiasi wasm, dan membungkus `fetch` / `tcp` dengan JSPI
- `src/worker/tcp.js`: implementasi baca-tulis `connect()` dari `cloudflare:sockets`
- `src/worker/upstream.js`: Worker upstream dengan penundaan `scheduler.wait()`

**Konfigurasi dan skrip (direktori root dan `lib/`)**

- `workerd.capnp`: konfigurasi `workerd` lokal yang mandiri
- `moon.mod`, `package.json`: daftar modul MoonBit dan dependensi Bun
- `build.js` / `lib/build.js`: mengompilasi MoonBit, kompresi `moon-wasm-opt`, dan statistik ukuran Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: pemeriksaan import statis dan pengujian integrasi `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: memulai `workerd` lokal dan layanan echo TCP
- `dist.js` / `lib/cloudflare.js`: mengunggah Worker melalui Cloudflare API dan melakukan verifikasi online

### Versi toolchain

| Alat | Versi |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Empat, langkah demi langkah

### Langkah 1: Jalankan dulu

Setelah menginstal dependensi, jalankan `./test.js` untuk memastikan MoonBit, Bun, dan `workerd` di mesin lokal dapat bekerja sama dengan baik:

```sh
bun install
./test.js
```

Jika pengujian berhasil, outputnya akan seperti berikut:

```text
PASSED moon-build-release-wasm-opt: 6.2 KB -> 4.0 KB (saved 2.2 KB, 35.9%), br=1.8 KB
PASSED wasm-js-string-builtins-imports
PASSED workerd-start
PASSED http-root
PASSED http-hello-unicode-string
PASSED http-echo-post-body
PASSED string-analyze-builtins
PASSED string-analyze-empty
PASSED async-fetch-jspi
PASSED tcp-connect-local
PASSED http-not-found
PASSED http-method-not-allowed

SUMMARY passed=12 failed=0 skipped=0
```

Jika perlu meminta setiap rute secara manual, jalankan `./dev.js` untuk memulai layanan lokal. Skrip ini akan memantau `127.0.0.1:8787` (HTTP) dan `127.0.0.1:19999` (echo TCP) secara bersamaan:

```sh
./dev.js
```

Selanjutnya, Anda dapat memverifikasi antarmuka menggunakan `curl`:

```sh
# Status runtime, fungsi yang diekspor, dan dukungan JSPI
curl http://127.0.0.1:8787/

# Mengirim parameter bahasa Mandarin, mengembalikan string sapaan
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Menganalisis string campuran ASCII, Mandarin, dan Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Mengirim dan menerima teks multi-baris melalui POST
curl -X POST --data-binary 'line1
Halo 👋' http://127.0.0.1:8787/echo

# Melakukan permintaan asinkron ke antarmuka penundaan upstream melalui JSPI
curl 'http://127.0.0.1:8787/fetch'

# Melakukan permintaan ke layanan echo TCP lokal di port 19999 melalui JSPI dan connect()
curl 'http://127.0.0.1:8787/tcp'

# Mengirim permintaan HTTP/1.0 mentah ke example.com:80 melalui TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kode repositori juga telah di-deploy ke <https://mooncf-app.5kk.workers.dev/>. Ganti `http://127.0.0.1:8787` dalam perintah di atas dengan alamat online untuk mengaksesnya langsung (batasan TCP online dapat dilihat pada Langkah 4).

### Langkah 2: Zero-copy string (JS String Builtins)

Tanpa JS String Builtins, pertukaran string antara JS dan Wasm memerlukan konversi pengodean dan penyalinan melalui memori linear. Setelah fitur ini diaktifkan, `String` MoonBit secara langsung merujuk ke string asli JS V8, sehingga tidak ada lagi penyalinan memori linear saat meneruskan parameter fungsi, mengembalikan nilai, atau menggabungkan string.

File konfigurasi paket root `src/moon.pkg` adalah sebagai berikut:

```moonbit
pkgtype(kind: "foreign_library")

import {
  "mooncf/src/text" @text,
  "mooncf/src/fetch" @fetch,
  "mooncf/src/tcp" @tcp,
}

options(
  link: {
    "wasm-gc": {
      "use-js-builtin-string": true,
      "imported-string-constants": "wasm:js/string-constants",
    },
  },
)
```

`foreign_library` menandakan bahwa paket root dikompilasi menjadi modul pustaka yang dapat dipanggil oleh host. Paket anak `src/text/moon.pkg`, `src/fetch/moon.pkg`, dan `src/tcp/moon.pkg` dideklarasikan sebagai `pkgtype(kind: "library")` dan dikonfigurasi dengan opsi tautan `wasm-gc` yang sama.

`src/app.mbt` menggunakan `#export_name(...)` untuk mengekspor fungsi titik masuk, sedangkan `src/text/text.mbt` langsung menggunakan metode string standar:

```moonbit
///|
pub fn hello(name : String) -> String {
  "Hello, " + name + "! 👋"
}

///|
pub fn analyze(text : String) -> String {
  let code_units = text.length()
  let code_points = text.char_length()
  let first = match text.get_char(0) {
    Some(c) => c.to_string()
    None => "<empty>"
  }
  let prefix = text.clamped_view(start=0, end=3).to_owned()
  let reversed = text.rev()
  "code_units=" +
  code_units.to_string() +
  "|code_points=" +
  code_points.to_string() +
  "|first=" +
  first +
  "|prefix=" +
  prefix +
  "|reversed=" +
  reversed
}
```

Saat `"Hello 世界 👋"` dikirim, `/analyze` mengembalikan `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` menempati 2 unit kode UTF-16, sehingga `length()` adalah `11`, sedangkan `char_length()` yang menghitung berdasarkan kode titik Unicode adalah `10`. `rev()` juga tidak akan merusak pasangan surrogate.

Sisi host harus mengaktifkan flag kompatibilitas di `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Jika flag ini tidak ada, `workerd` akan menganggap `wasm:js-string` sebagai import biasa dan mencarinya, yang menyebabkan kegagalan instansiasi.

Dengan menggunakan `lib/wasm.js` untuk menganalisis `_build/mooncf.wasm`, semua import statis dapat dilihat:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 global konstanta string
```

Namun, saat mengakses `GET /` pada runtime `workerd`, `WebAssembly.Module.imports()` hanya akan mengembalikan `env`, karena builtins dan konstanta string telah disediakan langsung oleh embedder.

### Langkah 3: `fetch` asinkron (JSPI)

`moonbitlang/core/async` saat ini belum memiliki implementasi event loop `wasm-gc`. Memanggil `@async.sleep` secara langsung akan menghasilkan error `sleep() is unimplemented on WASM backend`. Proyek ini menggunakan JSPI untuk mengakses I/O asinkron: sisi MoonBit tetap menggunakan penulisan fungsi sinkron, sementara V8 akan menangguhkan dan melanjutkan tumpukan panggilan Wasm selama periode penantian.

Pertama, deklarasikan fungsi impor host `env.fetch` dengan tanda tangan sinkron di `src/fetch/fetch.mbt`:

```moonbit
///|
fn host_fetch(path : String) -> String = "env" "fetch"

///|
pub fn summarize(path : String) -> String {
  let body = host_fetch(path)
  let size = body.length()
  let preview = body.clamped_view(start=0, end=32).to_owned()
  "moonbit-fetched(" + preview + ") size=" + size.to_string()
}
```

Kemudian, siapkan pembungkus JSPI di kedua sisi `src/worker/wasm.js`: impor asinkron dibungkus dengan `WebAssembly.Suspending`, dan entri asinkron diekspor dengan `WebAssembly.promising` sebagai fungsi yang mengembalikan `Promise`:

```js
const imports = {
  env: {
    fetch: new WebAssembly.Suspending(async (path) => {
      const response = await env.UPSTREAM.fetch(new Request("http://upstream" + path));
      return await response.text();
    }),
    tcp: new WebAssembly.Suspending(async (host, port, request) => {
      try {
        return await tcpExchange(host, port, request);
      } catch (error) {
        return "TCP_ERROR: " + String(error?.message ?? error);
      }
    }),
  },
};
const instance = new WebAssembly.Instance(wasmModule, imports);
const ex = instance.exports;
return {
  hello: ex.hello,
  analyze: ex.analyze,
  fetchSummary: WebAssembly.promising(ex.fetch_summary),
  tcpExchange: WebAssembly.promising(ex.tcp_exchange),
};
```

Untuk memverifikasi proses suspensi dan pemulihan, `src/worker/upstream.js` menggunakan `await scheduler.wait(ms)` untuk membuat penundaan asinkron yang sesungguhnya:

```js
export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname !== "/delay") {
      return Response.json({ error: "not_found" }, { status: 404 });
    }
    const ms = Number(url.searchParams.get("ms") ?? 200);
    const body = url.searchParams.get("text") ?? "upstream ok";
    await scheduler.wait(ms);
    return new Response(body, {
      headers: { "content-type": "text/plain; charset=utf-8" },
    });
  },
};
```

Saat permintaan `/fetch?path=/delay?ms=300&text=...`, V8 masuk ke Wasm melalui `fetchSummary`, memanggil `host_fetch` yang memukul impor `Suspending` sehingga membatu frame stack saat ini; setelah respons `upstream.js` kembali, V8 memulihkan frame stack untuk melanjutkan eksekusi `summarize` dan akhirnya menyelesaikan `Promise`.

### Langkah 4: TCP Natif (`cloudflare:sockets`)

TCP keluaran menggunakan ulang mekanisme JSPI yang sama. `src/tcp/tcp.mbt` mendeklarasikan impor `host_tcp` dan memotong 64 karakter pertama untuk mengembalikan ringkasan:

```moonbit
///|
fn host_tcp(host : String, port : Int32, request : String) -> String = "env" "tcp"

///|
pub fn exchange(host : String, port : Int32, request : String) -> String {
  let response = host_tcp(host, port, request)
  let size = response.length()
  let preview = response.clamped_view(start=0, end=64).to_owned()
  "moonbit-tcp(" + preview + ") size=" + size.to_string()
}
```

`src/worker/tcp.js` memanggil `connect()` Cloudflare Workers untuk membangun koneksi dan membaca/menulis data stream, dengan batas baca per kali `MAX_BYTES = 65536`, dan menutup socket di blok `finally` saat selesai:

```js
import { connect } from "cloudflare:sockets";

const socket = connect({ hostname: host, port }, { secureTransport: "off" });
try {
  await socket.opened;
  const writer = socket.writable.getWriter();
  await writer.write(encoder.encode(request));
  const reader = socket.readable.getReader();
  ...
} finally {
  socket.close();
}
```

`src/worker/wasm.js` menambahkan `try/catch` pada `tcpExchange`; jika terjadi pengecualian koneksi, akan mengembalikan `"TCP_ERROR: <pesan_error>"` ke MoonBit.

Eksekusi lokal memerlukan izin `workerd` untuk mengakses loopback lokal dan jaringan. `workerd.capnp` mengonfigurasi layanan `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

`lib/tcp-server.js` yang mendukung mendengarkan `127.0.0.1:19999`, setelah menerima data akan menulis balik `"echo:" + payload` dan menutup koneksi. Di bawah `workerd` lokal independen, semua tes `/tcp` lolos; akun tes saat ini menjalankan `connect()` di Cloudflare produksi mengembalikan `TCP_ERROR: proxy request failed`, sehingga `./dist.js` secara default melewati validasi TCP produksi, dan dapat dipaksa dijalankan dengan `CF_TEST_TCP=1 ./dist.js`.

### Langkah 5: Optimasi Ukuran (`moon-wasm-opt`)

`lib/build.js` memanggil `moon-wasm-opt` bawaan toolchain MoonBit (Binaryen 125) untuk optimasi sekunder setelah kompilasi `release`:

| Tahap | Ukuran |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (berkurang 2.2 KB, penurunan 35.9%) |
| Setelah kompresi Brotli | `1.8 KB` |

Perintah yang digunakan adalah sebagai berikut:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Fungsi parameter dibagi menjadi tiga kelompok:

- `--enable-gc --enable-reference-types --enable-multivalue`: mengaktifkan dukungan WasmGC, tipe referensi, dan multi-nilai balik.
- `-O4 --converge`: optimasi tingkat tertinggi dan iterasi hingga ukuran tidak lagi berubah.
- `--strip-debug --strip-producers --strip-target-features`: menghapus informasi debug dan segmen metadata non-runtime.

Ada dua jenis pass yang tidak dapat diaktifkan: `--gto` / `--remove-unused-types` / `--type-merging` memerlukan asumsi `--closed-world` dan akan merusak modul perpustakaan dengan `imports` host; `--minify-imports` akan mengubah nama impor dan merusak konvensi modul serta pengikatan bawaan `workerd`.

### Langkah 6: Rute, Pengujian, dan Peluncuran

#### Rute HTTP

| Metode | Path | Keterangan |
| --- | --- | --- |
| `GET` | `/` | Informasi runtime, ekspor wasm, dan dukungan JSPI |
| `GET` | `/hello?name=World` | String dimasukkan ke MoonBit, dirangkai menjadi sapaan lalu dikembalikan |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Panjang UTF-16, jumlah kodepoint, karakter pertama, 3 karakter awal, hasil pembalikan |
| `POST` | `/echo` | String body permintaan bolak-balik (non-POST mengembalikan `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit memanggil `UPSTREAM.fetch` hulu melalui JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit memanggil `cloudflare:sockets` melalui JSPI |
| Lainnya | Path lainnya | Mengembalikan `404` `{ error: "not_found" }` |

#### Pengujian Otomatis dan Peluncuran

`./test.js` secara berurutan menyelesaikan tiga tahap validasi: membangun dan memverifikasi pengurangan ukuran, pemeriksaan statis 5 ekspor `wasm:js-string` dan konstanta `wasm:js/string-constants`, serta menjalankan `workerd` dan layanan TCP echo lokal untuk mengeksekusi semua kasus HTTP/JSPI/TCP di `lib/cases.js`.

Peluncuran produksi diselesaikan oleh `./dist.js` dan `lib/cloudflare.js` yang langsung memanggil Cloudflare Workers REST API v4, tanpa perlu menginstal `wrangler`. Sebelum peluncuran, ekspor `CF_ID` dan `CF_TOKEN` di `~/.config/token/cf.js` (atau tentukan path melalui `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token dengan izin editing Workers";
```

Setelah menjalankan `./dist.js`, skrip akan mengompilasi ulang dan mengoptimasi `.wasm`, mengunggah `mooncf-upstream` dan `mooncf-app` lalu mengikat `UPSTREAM`, mengaktifkan subdomain `workers.dev` untuk keduanya, kemudian menjalankan validasi `onlineCases` terhadap alamat produksi.

#### Perintah Umum

| Perintah | Keterangan |
| --- | --- |
| `bun install` | Instal dependensi (termasuk `workerd`) |
| `./build.js` | Bangun, optimasi, dan keluarkan ukuran `.wasm` dan Brotli |
| `./test.js` | Jalankan build, import statis, dan uji integrasi lokal |
| `./dev.js` | Jalankan `workerd` lokal (`127.0.0.1:8787`) dan layanan TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Rilis ke Cloudflare dan jalankan validasi online |
| `CF_TEST_TCP=1 ./dist.js` | Rilis dan paksa jalankan validasi TCP online |

## V. Rencana Langkah Berikutnya

Proyek saat ini telah memverifikasi cara kolaborasi `wasm-gc`, JS String Builtins, JSPI, dan `cloudflare:sockets`. Rencana selanjutnya adalah memperluas kapabilitas ini menjadi pustaka klien PostgreSQL dan Redis yang independen:

1. **Lapisan transmisi aliran byte (`mooncf/socket`)**: mengubah permintaan teks satu kali saat ini menjadi jembatan baca/tulis aliran byte biner koneksi panjang (`Bytes` / `Uint8Array`), mendukung `secureTransport: "off" | "on" | "starttls"`, peningkatan `socket.startTls()`, serta penanganan timeout.
2. **Klien Redis (`mooncf/redis`)**: implementasi parsing dan pengkodean streaming RESP2 / RESP3 dalam MoonBit murni, mendukung `AUTH` / `HELLO`, perintah KV/Hash/List/ZSet umum, Pipeline, serta `MULTI` / `EXEC`.
3. **Klien PostgreSQL (`mooncf/pg`)**: implementasi Wire Protocol v3 dalam MoonBit murni, termasuk `SSLRequest`, `StartupMessage`, autentikasi Cleartext / MD5 / SCRAM-SHA-256, kueri terparametri Simple/Extended Query, transaksi, dan dekode tipe umum.

## VI. Referensi

- [Blog resmi MoonBit: Penjelasan dukungan JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Dokumentasi resmi MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repositori proposal WebAssembly GC](https://github.com/WebAssembly/gc)
- [Proposal WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Proposal WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog resmi V8: Memperkenalkan API WebAssembly JSPI](https://v8.dev/blog/jspi)
- [Repositori open-source Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentasi Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentasi Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Alamat demo online mooncf](https://mooncf-app.5kk.workers.dev/)
