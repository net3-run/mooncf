# mooncf

MoonBit `wasm-gc` və müstəqil `workerd` üçün minimal praktik layihə. Hazırdakı status: HTTP routing, JS String Builtins sıfır kopyalı simvollar, JSPI asinxron `fetch` və `cloudflare:sockets` TCP bağlantıları uğurla işlək vəziyyətdədir; optimizasiya sonrası `.wasm` ölçüsü 4.0 KB (Brotli sıxıldıqdan sonra 1.8 KB).

Bu əsas üzərində layihənin növbəti addımı Cloudflare `connect()` əsasında MoonBit `wasm-gc`-ə istifadə üçün PostgreSQL (Wire Protocol v3) və Redis (RESP2 / RESP3) nativ bağlantı kitabxanalarının qablaşdırılması olacaq.

## I. Fon

Cloudflare Workers və onun açıq mənbəli işçilik mühiti `workerd` V8 İzolyasiyaları üzərində işləyir və skript paketinin həcmi ilə soyuq başlanğıc müddətinə ciddi məhdudiyyətlər qoyur. Belə bir mühitdə JavaScript-dən başqa dilin tətbiqi keçmişdə əsasən üç məsələdə dayanırdı:

- **İşçilik mühiti həcmi**: Zibil toplayıcılığı (GC) olan dillər (məsələn, Go) adətən işçilik mühitini və GC-yi birlikdə `.wasm`-a daxil edirlər, həcmi adətən bir neçə MB olur; Rust daha kiçik olmasına baxmayaraq, biznes məntiqində mülkiyyət və `wasm-bindgen` yapışqan kodlarını idarə etmək lazımdır.
- **Simvol kodlaşdırma/dekodlaşdırma xərcləri**: Ənənəvi Wasm-da yerli simvol tipi yoxdur, hər dəfə JS ilə Wasm arasında simvol ötürüldüyündə xətti yaddaşda UTF-8 / UTF-16 çevrilməsi və yaddaş kopyalanması tələb olunur.
- **Asinxron I/O uyğunlaşması**: Kənar məntiq geniş dərəcədə `fetch` və şəbəkə bağlantılarına əsaslanır, ənənəvi sinxron Wasm birbaşa JS `Promise`-ni gözləyə bilməz, Asyncify instruksiyasına keçmək isə məhsul həcmini artırır.

MoonBit üç WebAssembly xüsusiyyəti ilə bu üç tipdəki problemləri eyni vaxtda həll edir:

- **WasmGC**: Obekt düzülüşü və zibil toplayıcılığı birbaşa sahib V8 mühitinə təhvil verilir, `.wasm`-a işçilik mühitini daxil etmək lazım deyil.
- **JS String Builtins**: `wasm:js-string` və `wasm:js/string-constants` vasitəsilə MoonBit `String` birbaşa V8-dəki JS simvol obektinə uyğun gəlir, sıfır kopyalı argument ötürmə və qaytarma təmin olunur.
- **JSPI (JavaScript Promise İnteqrasiyası)**: `WebAssembly.Suspending` və `WebAssembly.promising` vasitəsilə V8 Wasm çağırma stekini saxlayır və bərpa edir, bu da MoonBit-in sahibin asinxron API-lərini adi sinxron üslubda çağırmasına imkan verir.

Erkən `workerd` statik `.wasm` modullarını yükləyərkən JS String Builtins üçün lazım olan kompilyasiya parametrini ötürməzdi, nəticədə `wasm:js-string`-ı olan modulların instansiasiyası uğursuz olurdu. Yeni `workerd` versiyası (bu məqalədə təsdiqlənmiş versiya `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` uyğunluq nişanını əlavə etdi və JSPI-ni yerli şəkildə təmin etdi, bu da bu kombinasiyanın həm yerli, həm də canlı mühitdə tam işləməsinə imkan verdi.

## II. Məqsəd

1. Birbaşa ayrılıb yenidən istifadə oluna bilən MoonBit `wasm-gc` + `workerd` minimal layihə şablonu təqdim etmək.
2. `JS String Builtins`-in ASCII, Çin simvolları və Emoji surrogat cütlərində sıfır kopyalı qarşılıqlı keçərdiliyini təsdiqləmək.
3. JSPI vasitəsilə asinxron `fetch` və `cloudflare:sockets` xarici TCP bağlantılarının köprüləndirilməsini təsdiqləmək.
4. `moon-wasm-opt` həcm kəsimi parametrlərini, yerli avtomatlaşdırılmış testlər və Cloudflare API yayım skriptlərini təqdim etmək, gələcəkdə PostgreSQL / Redis bağlantı kitabxanalarının qablaşdırılması üçün əsas qoymaq.

## III. Struktur və alətlər zənciri

### Çağırma münasibətləri

```mermaid
flowchart TD
    Client["HTTP Müraciətçi (curl / brauzer)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP routing"]
        WasmJS["src/worker/wasm.js — JSPI qabığı (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"İdxar edilən funksiyaları çağırır"| WasmJS
        WasmJS <-->|"Sıfır kopyalı String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI saxlama/bərpa)"| Upstream
        Wasm -.->|"env.tcp (JSPI saxlama/bərpa)"| TcpJS
    end

    TcpJS -->|"connect() xarici TCP"| TcpSrv["TCP server (127.0.0.1:19999 / ictimai)"]
```

`index.js` sorğuları qəbuledir və routing-ə paylayır, `wasm.js` `.wasm`-ı instansiya edir və JSPI vasitəsilə asinxron qabiliyyətləri köprüləndirir, simvol eməri və nəticənin qurulması `_build/mooncf.wasm`-də icra olunur.

### Qovluq siyahısı

**MoonBit mənbə kodları (`src/`)**

- `src/moon.pkg`: Kök paket konfiqurasiyası, `foreign_library` tipi və `wasm-gc` link parametrlərini bəyan edir
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` idxar edir
- `src/text/`: `text.mbt` və `moon.pkg`, simvol birləşdirməsi və Unicode analizi
- `src/fetch/`: `fetch.mbt` və `moon.pkg`, `env.fetch`-i idxal edir və cavab xülasəsini qaytarır
- `src/tcp/`: `tcp.mbt` və `moon.pkg`, `env.tcp`-ni import edir və TCP cavab xülasəsini qaytarır

**Worker ev sahib qatı (`src/worker/`)**

- `src/worker/index.js`: `workerd` girişi və HTTP marşrutlaşması
- `src/worker/wasm.js`: wasm-ı instanslaşdırır və `fetch` / `tcp`-ni JSPI ilə bəzəyir
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` oxuma-yazma tətbiqi
- `src/worker/upstream.js`: `scheduler.wait()` gecikməli yuxarı axın Worker

**Konfiqurasiya və skriptlər (kök qovluğu və `lib/`)**

- `workerd.capnp`: yerli müstəqil `workerd` konfiqurasiyası
- `moon.mod`, `package.json`: MoonBit modulu və Bun asılılıqlar siyahısı
- `build.js` / `lib/build.js`: MoonBit kompilyasiyası, `moon-wasm-opt` sıxlaşdırma və Brotli həcm statistikası
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: statik importlar yoxlaması və `workerd` inteqrasiya testləri
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: yerli `workerd` və TCP echo xidmətinin başlatılması
- `dist.js` / `lib/cloudflare.js`: Cloudflare API vasitəsilə Worker-ın yüklənməsi və onlayn təsdiqləmə

### Alət zənciri versiyaları

| Alət | Versiya |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Dörd, Addım-addım praktika

### 1-ci addım: Əvvəla işə salmaq

Asılılıqları qurağından sonra `./test.js`-i işə salın və yerli MoonBit, Bun və `workerd`-in normal birlikdə işlədiyini təsdiqləyin:

```sh
bun install
./test.js
```

Testlər uğurla keçdikdə nəticə aşağıdakı kimidir:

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

Əl ilə müxtəlif marşrutlara istəklər göndərmək üçün `./dev.js`-i işə salıb yerli xidməti başlada bilərsiniz. Bu skript eyni zamanda `127.0.0.1:8787` (HTTP) və `127.0.0.1:19999` (TCP echo) portlarında dinləyir:

```sh
./dev.js
```

Daha sonra interfeysi `curl` ilə yoxlaya bilərsiniz:

```sh
# İşletmə sistemi, eksport olunmuş funksiya və JSPI dəstək statusu
curl http://127.0.0.1:8787/

# Çin dilində parametr ötürülür, salamlaşma sətiri qaytarılır
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, Çin dili və Emoji-nin qarışdırıldığı sətirin analizi
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST çoxsətirli mətnin gedib-gəlişi
curl -X POST --data-binary 'line1
Salam 👋' http://127.0.0.1:8787/echo

# JSPI vasitəsilə yuxarı axın gecikmə interfeysinə asinxron istək
curl 'http://127.0.0.1:8787/fetch'

# JSPI və connect() vasitəsilə yerli 19999 port TCP echo xidmətinə istək
curl 'http://127.0.0.1:8787/tcp'

# TCP vasitəsilə example.com:80-ə xam HTTP/1.0 istəyin göndərilməsi
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kod deposu <https://mooncf-app.5kk.workers.dev/> ünvanına da deploy olunub. Yuxarıdakı əmrlərdəki `http://127.0.0.1:8787`-i onlayn ünvanla əvəz etməklə birbaşa məlumatı görə bilərsiniz (onlayn TCP məhdudiyyətləri 4-cü addımda qeyd olunub).

### 2-ci addım: Sətir sıfır kopyalama (JS String Builtins)

JS String Builtins olmadıqda, JS ilə Wasm arasında sətir mübadiləsi xətti yaddaş üzərindən kodlaşdırma çevirməsi və kopyalama tələb edir. Bu xüsusiyyət əktivləşdirildikdə, MoonBit-in `String`-i V8-in yerli JS sətir referansına birbaşa uyğun gəlir; funksiya parametrlərinin ötürülməsi, qaytarılması və sətirlərin birləşdirilməsi daha artıq xətti yaddaş kopyalanmır.

Kök paket konfiqurasiya faylı `src/moon.pkg` aşağıdakı kimidir:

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

`foreign_library` kök paketin ev sahib tərəfindən çağrılan kitabxana modulu kimi kompilyasiya olunduğunu göstərir. Alt paketlər `src/text/moon.pkg`, `src/fetch/moon.pkg` və `src/tcp/moon.pkg` `pkgtype(kind: "library")` kimi elan olunur və eyni `wasm-gc` linkləmə seçimləri konfiqurasiya edilmişdir.

`src/app.mbt` giriş funksiyasını `#export_name(...)` ilə eksport edir, `src/text/text.mbt` isə standart sətir metodlarından birbaşa istifadə edir:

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

`"Hello 世界 👋"` ötürüldəndə, `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` qaytarır. Emoji `👋` 2 UTF-16 kod vahidini tutur, buna görə də `length()` `11`-dir, Unicode kod nöqtəsinə görə sayılan `char_length()` isə `10`-dur; `rev()` proxy cütlərini qırmır.

Ev sahib tərəfində uyğunluq bayrağı `workerd.capnp`-də mütləq aktivləşdirilməlidir:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Bu bayraq olmasa, `workerd` `wasm:js-string`-i adi import kimi axtaracaq və instanslaşdırma uğursuz olacaq.

`lib/wasm.js` ilə `_build/mooncf.wasm`-i təhlil etdikdə bütün statik importlar görünür:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 sətir sabit global
```

`workerd` işləyərkən `GET /` istəyi zamanı `WebAssembly.Module.imports()` yalnız `env` qaytarır, çünki builtins və sətir sabitləri embedder tərəfindən birbaşa təmin edilmişdir.

### 3-cü addım: Asinxron `fetch` (JSPI)

`moonbitlang/core/async` hazırda `wasm-gc` hadisə dövrü tətbiqinə malik deyil, birbaşa `@async.sleep` çağrısı `sleep() is unimplemented on WASM backend` xatası verir. Bu layihə asinxron I/O üçün JSPI-dən istifadə edir: MoonBit tərəfdə sinkron funksiya üslubu qorunur, gözləmə dövründə V8 Wasm çağırış stogunu dayandırır və bərpa edir.

Əvvəlcə `src/fetch/fetch.mbt` faylında sinxron imzaya uyğun host tərəfində idxal olunan `env.fetch` funksiyasını elan edin:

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

Davamında `src/worker/wasm.js` faylının hər iki tərəfində JSPI büküşünü hazırlayın: asinxron idxallar `WebAssembly.Suspending` ilə bükülür, asinxron giriş nöqtəsi isə `WebAssembly.promising` vasitəsilə `Promise` qaytaran funksiya kimi ixrac olunur:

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

Dayandırma və bərpa prosesini yoxlamaq üçün `src/worker/upstream.js` faylı `await scheduler.wait(ms)` vasitəsilə real asinxron gecikmə yaradır:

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

`/fetch?path=/delay?ms=300&text=...` sorğusu edildikdə V8 `fetchSummary` vasitəsilə Wasm-a daxil olur, `host_fetch`-i çağırır və `Suspending` idxalına uyğun gəldikdə cari yığın frame-ni dayandırır; `upstream.js` cavab qaytardıqda V8 yığın frame-ni bərpa edərək `summarize` funksiyasını icra etməyə davam edir və nəhayət `Promise`-i yerinə yetirir.

### 4-cü addım: Nativ TCP (`cloudflare:sockets`)

Çıxış TCP-si eyni JSPI mexanizmindən istifadə edir. `src/tcp/tcp.mbt` faylı `host_tcp` idxalını elan edir və ilk 64 simvolu götürərək xülasə qaytarır:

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

`src/worker/tcp.js` faylı Cloudflare Workers-ın `connect()` metodunu çağıraraq əlaqə qurur və axın məlumatlarını oxuyub yazır; hər oxuma əməliyyatının maksimum həcmi `MAX_BYTES = 65536` olub, sonlanma zamanı `finally` blokunda socket bağlanır:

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

`src/worker/wasm.js` faylı `tcpExchange` əməliyyatını `try/catch` ilə əhatə edir; əla

Yerli işlətmə üçün `workerd`-ə lokal loopback və şəbəkəyə çıxış icazəsi verilməlidir. `workerd.capnp` konfiqurasiyasında `internet` xidməti təyin edilib:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Bununla əlaqəli `lib/tcp-server.js` skripti `127.0.0.1:19999` ünvanını dinləyir, məlumat aldıqdan sonra `"echo:" + payload` cavabını göndərib əlaqəni bağlayır. Lokal müstəqil `workerd` şəraitində `/tcp` testlərinin hamısı uğurla keçir; hazırda test hesabı Cloudflare-in canlı mühitində `connect()` çağırışı edərkən `TCP_ERROR: proxy request failed` qaytarır. Buna görə `./dist.js` standart olaraq canlı mühitdə TCP yoxlamasını keçirib atır, lakin `CF_TEST_TCP=1 ./dist.js` əmri ilə məcburi şəkildə işlədilməsi mümkündür.

### 5-ci addım: Həcmin optimallaşdırılması (`moon-wasm-opt`)

`lib/build.js` `release` kompilyasiyasından sonra MoonBit alət zəncirinin tərkibinə daxil olan `moon-wasm-opt` (Binaryen 125) vasitəsilə ikinci optimallaşdırma mərhələsini həyata keçirir:

| Mərhələ | Həcm |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB azalma, 35.9% azalma) |
| Brotli ilə sıxıldıqdan sonra | `1.8 KB` |

İstifadə olunan əmrlər aşağıdakı kimidir:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrlər üç qrupa bölünür:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, istinad növləri və çoxqiymətli qaytarışların dəstəyini aktivləşdirir.
- `-O4 --converge`: Ən yüksək optimallaşdırma səviyyəsini tətbiq edir və həcm dəyişməyənədək iterasiyanı davam etdirir.
- `--strip-debug --strip-producers --strip-target-features`: Səhvətmə məlumatlarını və işləmə zamanı istifadə olunmayan metadata seqmentlərini çıxarır.

İki növ keçid aktivləşdirilə bilməz: `--gto` / `--remove-unused-types` / `--type-merging` keçidləri `--closed-world` fərziyyəsinə əsaslanır və host `imports`-ları olan kitabxana modullarını pozur; `--minify-imports` isə idxal adlarını dəyişərək `workerd`-in modul və daxili bağlama konvensiyalarını pozur.

### 6-cı addım: Marşrutlaşdırma, test və yayım

#### HTTP marşrutları

| Metod | Yol | Açıklama |
| --- | --- | --- |
| `GET` | `/` | İşləmə zamanı, Wasm ixracları və JSPI dəstəyi haqqında məlumat |
| `GET` | `/hello?name=World` | Sətr MoonBit-ə ötürülür, salam birləşdirilərək qaytarılır |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 uzunluğu, kod nöqtələrinin sayı, ilk simvol, ilk 3 simvol və tərsinə çevrilmiş nəticə |
| `POST` | `/echo` | Sorğu gövdəsindəki sətr geri qaytarılır (POST olmayan metodlar üçün `405` qaytarılır) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit, JSPI vasitəsilə yuxarı axındakı `UPSTREAM.fetch`-i çağırır |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit, JSPI vasitəsilə `cloudflare:sockets`-ı çağırır |
| Digər | Digər yollar | `404` `{ error: "not_found" }` qaytarılır |

#### Avtomatlaşdırılmış test və yayım

`./test.js` ardıcıl olaraq üç yoxlama mərhələsini həyata keçirir: quruluşu yoxlayaraq həcmin azaldılmasını təsdiqləyir, `wasm:js-string` üzrə 5 ixracı və `wasm:js/string-constants` sabitlərini statik yoxlayır, `workerd`-i və lokal TCP echo xidmətini işə salaraq `lib/cases.js` faylındakı bütün HTTP/JSPI/TCP hallarını sınaqdan keçirir.

Canlı mühitə yerləşdirmə `./dist.js` və `lib/cloudflare.js` vasitəsilə Cloudflare Workers REST API v4-ə birbaşa çağırış edərək həyata keçirilir; `wrangler` quraşdırmağa ehtiyac yoxdur. Yerləşdirmədən əvvəl `~/.config/token/cf.js` faylında (və ya `CF_CONFIG` vasitəsilə göstərilən yolda) `CF_ID` və `CF_TOKEN` dəyərlərini ixrac edin:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers redaktə hüququna malik API Token";
```

`./dist.js` icra edildikdən sonra skrip `.wasm`-ı yenidən kompilyasiya edib optimallaşdıracaq, `mooncf-upstream` və `mooncf-app`-i yükləyəcək, `UPSTREAM`-i bağlayacaq, hər ikisi üçün `workers.dev` alt-domenlərini aktivləşdirəcək, sonra onlayn ünvan üzərində `onlineCases` yoxlanmasını aparacaq.

#### Ümumi əmrlər

| Əmr | İzah |
| --- | --- |
| `bun install` | Asılılıqları quraşdırır (`workerd` daxil olmaqla) |
| `./build.js` | Qurur, optimallaşdırır və `.wasm` ilə Brotli ölçüsünü göstərir |
| `./test.js` | Qurmanı, statik importları və lokal inteqrasiya testlərini işlədir |
| `./dev.js` | Lokal `workerd` (`127.0.0.1:8787`) və TCP echo xidmətini (`127.0.0.1:19999`) işə salır |
| `./dist.js` | Cloudflare-ə yayır və onlayn yoxlamasını icra edir |
| `CF_TEST_TCP=1 ./dist.js` | Yayır və onlayn TCP yoxlamasını məcburi icra edir |

## Beş. Növbəti addımlar

Hazırkı layihə `wasm-gc`, JS String Builtins, JSPI və `cloudflare:sockets` əməkdaşlıq üsulunu təsdiqləyib; gələcəkdə bu əsasda qabiliyyətləri müstəqil PostgreSQL və Redis istifadəçi kitabxanalarına genişləndirmək planlaşdırılır:

1. **Bayt axını ötürmə qatı (`mooncf/socket`)**: Mövcud tək dəfəlik mətn istəyini uzun bağlantılı binar bayt axınına (`Bytes` / `Uint8Array`) oxuma-yazma körpüsünə çevirir; `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` yüksəldməsini və vaxt keçməsi idarəetməsini dəstəkləyir.
2. **Redis müştərisi (`mooncf/redis`)**: Təmiz MoonBit-lə RESP2 / RESP3 axınlı təhlil və kodlaşdırma həyata keçirilir; `AUTH` / `HELLO`, adi KV/Hash/List/ZSet əmrləri, Pipeline və `MULTI` / `EXEC` dəstəklənir.
3. **PostgreSQL müştərisi (`mooncf/pg`)**: Təmiz MoonBit-lə Wire Protocol v3 həyata keçirilir; `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 autentifikasiyası, Sadə/Genişləndirilmiş Sorğuda parametrləşdirilmiş sorğular, tranzaksiyalar və adi tiplərin dekoduşu daxildir.

## Altı. İstinad mənbələri

- [MoonBit rəsmi bloq: JS String Builtins dəstəyi haqqında məlumat](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit rəsmi sənədləri](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC təklif anbarı](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins təklifi](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise İnteqrasiyası (JSPI) təklifi](https://github.com/WebAssembly/js-promise-integration)
- [V8 rəsmi bloq: WebAssembly JSPI API-nin təqdim edilməsi](https://v8.dev/blog/jspi)
- [Cloudflare workerd açıq kod anbarı](https://github.com/cloudflare/workerd)
- [Cloudflare Workers sənədləri: TCP Socketlər (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers sənədləri: Uyğunluq işarələri](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf onlayn nümayişi ünvanı](https://mooncf-app.5kk.workers.dev/)
