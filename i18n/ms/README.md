# mooncf

Modul praktikum minimum bagi MoonBit `wasm-gc` bersama `workerd` berdikari. Lali ini telah berjaya membuktikan pengaliran HTTP, senarai bina JS String Builtins salinan sifar, `fetch` asinkron JSPI, dan sambungan TCP `cloudflare:sockets`. Selepas pengoptimuman, saiz `.wasm` ialah 4.0 KB (1.8 KB selepas mampatan Brotli).

Berdasarkan garis dasar ini, langkah seterusnya projek ialah membungkus pustaka sambungan asli PostgreSQL (Wire Protocol v3) dan Redis (RESP2 / RESP3) untuk kegunaan MoonBit `wasm-gc` berdasarkan `connect()` Cloudflare.

## I. Latar Belakang

Cloudflare Workers dan runtime terbuka `workerd` beroperasi pada V8 Isolates, dengan had ketat terhadap saiz pakej script dan masa permulaan sejuk. Dalam persekitaran sedemikian, pengenalan bahasa bukan JavaScript pada asasnya menghadapi tiga halangan:

- **Saiz masa jalan**: Bahasa yang mempunyai pengutipan sampah (contohnya Go) biasanya perlu membungkus masa jalan dan GC bersama ke dalam `.wasm`, dan saiznya sering mencapai beberapa MB; walaupun saiz Rust kecil, logik perniagaan perlu mengurus pemilikan dan gam `wasm-bindgen`.
- **Kelemaian penyahkodan dan pengekodan rentetan**: Wasm tradisional tidak mempunyai jenis rentetan asli; setiap kali rentetan dihantar antara JS dan Wasm, penukaran UTF-8 / UTF-16 dan salinan memori perlu dilakukan dalam memori linear.
- **Penyesuaian I/O asinkron**: Logik pinggir banyak bergantung pada `fetch` dan sambungan rangkaian; Wasm segerak tradisional tidak boleh menunggu `Promise` JS secara langsung, dan penggunaan penyuntikan Asyncify pula akan menggandakan saiz hasil.

MoonBit dan tiga ciri WebAssembly ini menyelesaikan ketiga-tiga jenis masalah tersebut secara serentak:

- **WasmGC**: Susun atur objek dan pengutipan sampah diserahkan terus kepada enjin hos V8, jadi tidak perlu membungkus masa jalan ke dalam `.wasm`.
- **JS String Builtins**: Melalui `wasm:js-string` dan `wasm:js/string-constants`, `String` MoonBit dipadankan terus dengan objek rentetan JS dalam V8, membolehkan penghantaran dan pemulangan parameter tanpa salinan.
- **JSPI (JavaScript Promise Integration)**: Melalui `WebAssembly.Suspending` dan `WebAssembly.promising`, V8 menggantung dan memulihkan timbunan panggilan Wasm, membolehkan MoonBit memanggil API asinkron hos dengan penulisan segerak biasa.

Versi awal `workerd` tidak menghantar pilihan kompilasi yang diperlukan untuk JS String Builtins semasa memuatkan modul `.wasm` statik, menyebabkan kegagalan penginstansian modul yang mengandungi `wasm:js-string`. Versi baharu `workerd` (versi yang disahkan dalam artikel ini `workerd@1.20261216.1` / V8 `16.0.141.12`) telah menambah tanda keserasian `wasm_esm_integration_builtins` dan turut menyediakan JSPI secara asli, membolehkan gabungan ini berjalan sepenuhnya secara tempatan dan dalam talian.

## II. Matlamat

1. Menyediakan templat projek minimum MoonBit `wasm-gc` + `workerd` yang boleh diurai dan digunakan semula secara langsung.
2. Mengesahkan komunikasi tanpa salinan bagi `JS String Builtins` dengan ASCII, bahasa Cina dan pasangan proksi Emoji.
3. Mengesahkan penyambungan `fetch` asinkron dan sambungan TCP keluar `cloudflare:sockets` melalui JSPI.
4. Bagi parameter pemotongan saiz `moon-wasm-opt`, ujian automatik tempatan dan skrip pelepasan API Cloudflare, untuk meletakkan asas pembungkusan pustaka sambungan PostgreSQL / Redis pada masa hadapan.

## Tiga, Struktur dan Rantaian Alat

### Hubungan Panggilan

```mermaid
flowchart TD
    Client["Klien HTTP (curl / pelayar)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — penghalaan HTTP"]
        WasmJS["src/worker/wasm.js — pembungkusan JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"memanggil fungsi dieksport"| WasmJS
        WasmJS <-->|"String salinan sifar (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI tangguh/pulihkan)"| Upstream
        Wasm -.->|"env.tcp (JSPI tangguh/pulihkan)"| TcpJS
    end

    TcpJS -->|"connect() TCP keluar"| TcpSrv["Perkhidmatan TCP (127.0.0.1:19999 / awam)"]
```

`index.js` bertanggungjawab menerima permintaan dan menghala laluan, `wasm.js` bertanggungjawab menginstansiasi `.wasm` dan menggunakan JSPI untuk menjambati keupayaan asinkron, manakala pemprosesan rentetan dan pemasangan hasil dijalankan dalam `_build/mooncf.wasm`.

### Senarai Direktori

**Kod sumber MoonBit（`src/`）**

- `src/moon.pkg`：konfigurasi pakej akar, mengisytiharkan jenis `foreign_library` dan pilihan pautan `wasm-gc`
- `src/app.mbt`：mengeksport `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`：`text.mbt` dan `moon.pkg`, penyambungan rentetan dan analisis Unicode
- `src/fetch/`：`fetch.mbt` dan `moon.pkg`, mengimport `env.fetch` dan mengembalikan ringkasan respons
- `src/tcp/`: `tcp.mbt` dan `moon.pkg`, mengimport `env.tcp` dan mengembalikan ringkasan respons TCP

**Lapisan Host Worker (`src/worker/`)**

- `src/worker/index.js`: titik masuk `workerd` dan laluan HTTP
- `src/worker/wasm.js`: meminstansiasi wasm dan membungkus `fetch` / `tcp` dengan JSPI
- `src/worker/tcp.js`: implementasi baca/tulis `connect()` untuk `cloudflare:sockets`
- `src/worker/upstream.js`: Worker hulu dengan kelewatan `scheduler.wait()`

**Konfigurasi dan Skrip (Direktori Akar dan `lib/`)**

- `workerd.capnp`: konfigurasi `workerd` setempat berdikari
- `moon.mod`, `package.json`: senarai modul MoonBit dan ketergantungan Bun
- `build.js` / `lib/build.js`: kompilasi MoonBit, pemampatan `moon-wasm-opt` dan statistik saiz Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: semakan import statik dan ujian integrasi `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: melancarkan `workerd` setempat dan perkhidmatan TCP echo
- `dist.js` / `lib/cloudflare.js`：Muat naik Worker melalui Cloudflare API dan lakukan pengesahan dalam talian

### Versi rantaian alat

| Alat | Versi |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Empat, Langkah demi Langkah Secara Praktikal

### Langkah 1: Jalankan Dahulu

Selepas memasang kebergantungan, jalankan `./test.js` untuk mengesahkan bahawa MoonBit, Bun dan `workerd` pada mesin tempatan semuanya boleh bekerjasama dengan normal:

```sh
bun install
./test.js
```

Selepas ujian berjaya, outputnya seperti berikut:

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

Jika perlu meminta setiap laluan secara manual, jalankan `./dev.js` untuk memulakan perkhidmatan tempatan. Skrip ini akan memantau `127.0.0.1:8787`（HTTP）dan `127.0.0.1:19999`（TCP echo）serentak:

```sh
./dev.js
```

Kemudian boleh guna `curl` untuk mengesahkan titik akhir:

```sh
# Status Masa Jalan, Fungsi Eksport dan Sokongan JSPI
curl http://127.0.0.1:8787/

# Hantar parameter bahasa Cina, kembalikan rentetan salam
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analisis rentean campuran ASCII, bahasa Cina dan Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Pergi-balik teks berbilang baris melalui POST
curl -X POST --data-binary 'line1
Hai 👋' http://127.0.0.1:8787/echo

# Permintaan asinkron ke antara muka hulu berlemah melalui JSPI
curl 'http://127.0.0.1:8787/fetch'

# Permintaan perkhidmatan gema TCP port 19999 tempatan melalui JSPI dan connect()
curl 'http://127.0.0.1:8787/tcp'

# Hantar permintaan HTTP/1.0 mentah ke example.com:80 melalui TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kod repositori juga telah dideploy ke <https://mooncf-app.5kk.workers.dev/>. Gantikan `http://127.0.0.1:8787` dalam arahan di atas dengan alamat dalam talian untuk terus mengakses（had TCP dalam talian lihat Langkah 4）.

### Langkah 2: Salinan Sifar Rentetan（JS String Builtins）

Tanpa JS String Builtins, pertukaran rentetan antara JS dan Wasm memerlukan penukaran penkodan dan penyalinan melalui memori linear. Selepas ciri ini diaktifkan, `String` MoonBit secara langsung berkaitan dengan rujukan rentetan JS asli V8; penghantaran parameter fungsi, pemulangan dan penyambungan rentetan tidak lagi menyalin memori linear.

Fail konfigurasi pakej akar `src/moon.pkg` seperti berikut:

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

`foreign_library` menunjukkan pakej akar dikompil menjadi modul pustaka untuk dipanggil oleh hos. Pakej anak `src/text/moon.pkg`、`src/fetch/moon.pkg` dan `src/tcp/moon.pkg` diisytiharkan sebagai `pkgtype(kind: "library")` dan dikonfigurasikan dengan pilihan pautan `wasm-gc` yang sama.

`src/app.mbt` menggunakan `#export_name(...)` untuk mengeksport fungsi permulaan, manakala `src/text/text.mbt` menggunakan kaedah rentetan standard secara langsung:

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

Bila menghantar `"Hello 世界 👋"`, `/analyze` mengembalikan `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` mengambil 2 unit kod UTF-16, maka `length()` ialah `11`, `char_length()` mengira ikut titik kod Unicode ialah `10`, dan `rev()` juga tidak akan merosakkan pasangan proksi.

Di sisi hos, tanda keserasian mesti diaktifkan dalam `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Jika tanda ini tiada, `workerd` akan menganggap `wasm:js-string` sebagai carian import biasa, menyebabkan kegagalan penginstansian.

Dengan menggunakan `lib/wasm.js` untuk memparse `_build/mooncf.wasm`, semua import statik boleh dilihat：

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 pemalar string global
```

Manakala dalam runtime `workerd` mengakses `GET /`, `WebAssembly.Module.imports()` akan hanya mengembalikan `env`, kerana builtins dan pemalar string telah disediakan secara langsung oleh embedder.

### Langkah 3：`fetch` asinkron (JSPI)

`moonbitlang/core/async` saat ini belum mempunyai implementasi event loop `wasm-gc`, memanggil `@async.sleep` secara langsung akan memaparkan ralat `sleep() is unimplemented on WASM backend`. Projek ini menggunakan JSPI untuk penyambungan I/O asinkron：sisi MoonBit mengekalkan cara penulisan fungsi sinkron, semasa menunggu V8 akan menangguhkan dan memulakan semula stack panggilan Wasm.

Mula-mula, nyatakan fungsi import hos `env.fetch` mengikut tanda serentak dalam `src/fetch/fetch.mbt`:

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

Seterusnya, siapkan pembungkusan JSPI di kedua-dua hujung `src/worker/wasm.js`: import asinkron dibungkus dengan `WebAssembly.Suspending`, pintu masuk asinkron dieksport sebagai fungsi yang mengembalikan `Promise` menggunakan `WebAssembly.promising`:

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

Untuk mengesahkan proses menangguhkan dan memulihkan, `src/worker/upstream.js` menggunakan `await scheduler.wait(ms)` untuk membina kelewatan asinkron sebenar:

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

Apabila permintaan kepada `/fetch?path=/delay?ms=300&text=...`, V8 memasuki Wasm melalui `fetchSummary`, memanggil `host_fetch` yang terkena import `Suspending` lalu menangguhkan bingkai tumpuan semasa; apabila respons `upstream.js` kembali, V8 memulihkan bingkai tumpuan dan meneruskan eksekusi `summarize` serta akhirnya melunaskan `Promise`.

### Langkah 4: TCP Asli (`cloudflare:sockets`)

TCP keluaran menggunakan semula mekanisme JSPI yang sama. `src/tcp/tcp.mbt` menyatakan import `host_tcp` dan memotong 64 aksara pertama untuk mengembalikan ringkasan:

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

`src/worker/tcp.js` memanggil `connect()` Cloudflare Workers untuk membina sambungan dan membaca/menulis data aliran; had bacaan sekali ialah `MAX_BYTES = 65536`, dan socket ditutup dalam blok `finally` pada penghujung:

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

`src/worker/wasm.js` menambah `try/catch` untuk `tcpExchange`; apabila menghadapi kecualian sambungan, akan mengembalikan `"TCP_ERROR: <makluman ralat>"` kepada MoonBit.

Peng

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Fail pendamping `lib/tcp-server.js` mendengar pada `127.0.0.1:19999`, selepas menerima data akan menulis balik `"echo:" + payload` dan menutup sambungan. Semua ujian `/tcp` di bawah `workerd` tempatan lulus; akaun ujian semasa pada Cloudflare dalam talian menjalankan `connect()` mengembalikan `TCP_ERROR: proxy request failed`, jadi `./dist.js` secara lalai melewati pengesahan TCP dalam talian, boleh dipaksa dilaksanakan melalui `CF_TEST_TCP=1 ./dist.js`.

### Langkah 5: Optimumisasi saiz (`moon-wasm-opt`)

`lib/build.js` memanggil `moon-wasm-opt` (Binaryen 125) yang terbina dalam toolchain MoonBit selepas kompilasi `release` untuk pengoptimuman fasa kedua:

| Fasa | Saiz |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (berkurang 2.2 KB, penurunan 35.9%) |
| Selepas mampatan Brotli | `1.8 KB` |

Perintah yang digunakan adalah seperti berikut:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Kesan parameter dibahagikan kepada tiga kumpulan:

- `--enable-gc --enable-reference-types --enable-multivalue`: mengaktifkan sokongan WasmGC, jenis rujukan dan nilai pemulangan berbilang.
- `-O4 --converge`: pengoptimuman peringkat tertinggi dan iterasi sehingga saiz tidak berubah lagi.
- `--strip-debug --strip-producers --strip-target-features`: membuang maklumat debugging dan segmen metadata bukan runtime.

Terdapat dua kelas pass yang tidak boleh diaktifkan: `--gto` / `--remove-unused-types` / `--type-merging` memerlukan andaian `--closed-world`, akan merosakkan modul pustaka dengan `imports` hos; `--minify-imports` akan menulis semula nama import, merosakkan konvensyen modul dan pengikatan terbina dalam `workerd`.

### Langkah 6: Laluan, ujian dan pelancaran

#### Laluan HTTP

| Kaedah | Laluan | Penerangan |
| --- | --- | --- |
| `GET` | `/` | Maklumat runtime, export wasm dan sokongan JSPI |
| `GET` | `/hello?name=World` | Rantai diproses masuk ke MoonBit untuk menyusun salam, kemudian dikembalikan |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Panjang UTF-16, bilangan kod titik, aksara pertama, 3 aksara pertama, hasil terbalik |
| `POST` | `/echo` | Rantai badan permintaan pergi-balik (bukan POST mengembalikan `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit melalui JSPI memanggil `UPSTREAM.fetch` upstream |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit melalui JSPI memanggil `cloudflare:sockets` |
| Lain-lain | Laluan lain | Mengembalikan `404` `{ error: "not_found" }` |

#### Pengujian automatik dan pelancaran

`./test.js` melengkapkan tiga langkah pengesahan secara berturutan: membina dan mengesahkan pengecilan saiz, menyemak secara statik 5 eksport `wasm:js-string` serta pemalar `wasm:js/string-constants`, dan melancarkan `workerd` bersama perkhidmatan gema TCP tempatan untuk menjalankan semua kes ujian HTTP/JSPI/TCP dalam `lib/cases.js`.

Penempatan dalam talian diselesaikan secara terus oleh `./dist.js` dan `lib/cloudflare.js` melalui panggilan REST API v4 Cloudflare Workers, tanpa memerlukan pemasangan `wrangler`. Sebelum penempatan, eksport `CF_ID` dan `CF_TOKEN` daripada `~/.config/token/cf.js` (atau tentukan laluan melalui `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token dengan kuasa sunting Workers";
```

Selepas `./dist.js` dilaksanakan, skrip akan mengompilasi semula dan mengoptimumkan `.wasm`, memuat naik `mooncf-upstream` dan `mooncf-app` serta mengikat `UPSTREAM`, mengaktifkan subdomain `workers.dev` untuk kedua-duanya, kemudian menjalankan pengesahan `onlineCases` pada alamat talian.

#### Perintah Lazim

| Perintah | Penerangan |
| --- | --- |
| `bun install` | Pasang bergantung (termasuk `workerd`) |
| `./build.js` | Bina, optimasi, dan output `.wasm` serta saiz Brotli |
| `./test.js` | Jalankan binaan, import statik dan ujian integrasi tempatan |
| `./dev.js` | Lancarkan `workerd` tempatan（`127.0.0.1:8787`）dan perkhidmatan TCP echo（`127.0.0.1:19999`） |
| `./dist.js` | Terbit ke Cloudflare dan jalankan pengesahan talian |
| `CF_TEST_TCP=1 ./dist.js` | Terbit dan paksa jalankan pengesahan TCP talian |

## Lima, Pelan Seterusnya

Projek semasa telah memverifikasi kaedah kolaborasi `wasm-gc`, JS String Builtins, JSPI dan `cloudflare:sockets`. Pelan seterusnya ialah meluaskan keupayaan ini menjadi perpustakaan klien PostgreSQL dan Redis yang berdikari：

1. **Lapisan Pemindahan Aliran Bait（`mooncf/socket`）**：Menukar permintaan teks satu kali semasa kepada jambatan baca/tulis aliran bait binari sambungan panjang（`Bytes` / `Uint8Array`）, menyokong `secureTransport: "off" | "on" | "starttls"`, naik taraf `socket.startTls()` dan pemprosesan tamat masa.
2. **Klien Redis（`mooncf/redis`）**：Menjalankan penguraian dan pengkodan aliran RESP2 / RESP3 dalam MoonBit tulen, menyokong `AUTH` / `HELLO`, perintah KV/Hash/List/ZSet lazim, Pipeline dan `MULTI` / `EXEC`.
3. **Klien PostgreSQL（`mooncf/pg`）**：Menjalankan Wire Protocol v3 dalam MoonBit tulen, termasuk `SSLRequest`, `StartupMessage`, pengesahan Cleartext / MD5 / SCRAM-SHA-256, carian tersuai Simple/Extended Query, transaksi dan penguraian jenis lazim.

## Enam, Rujukan

- [Blog rasmi MoonBit: Penjelasan sokongan JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Dokumentasi rasmi MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repositori cadangan WebAssembly GC](https://github.com/WebAssembly/gc)
- [Cadangan WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Cadangan WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog rasmi V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Repositori sumber terbuka Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentasi Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentasi Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Alamat demonstrasi talian mooncf](https://mooncf-app.5kk.workers.dev/)
