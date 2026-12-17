# mooncf

Projekt minimal praktik i MoonBit `wasm-gc` dhe `workerd` i pavarur. Aktualisht janë verifikuar me sukses rrugëtimi HTTP, vargut pa kopjim me JS String Builtins, `fetch`-i asinkron me JSPI dhe lidhjet TCP me `cloudflare:sockets`; pas optimizimit, madhësia e `.wasm` është 4.0 KB (1.8 KB pas kompresimit me Brotli).

Mbi këtë pikë referimi, hapi tjetër i projektit do të mbështjellet librari origjinale lidhjesh PostgreSQL (Wire Protocol v3) dhe Redis (RESP2 / RESP3) për MoonBit `wasm-gc`, të bazuar te `connect()` i Cloudflare.

## I. Konteksti

Cloudflare Workers dhe motori i tij i hapur `workerd` veprojnë mbi V8 Isolates, me kufizime të rrepta për madhësinë e paketës së skriptit dhe kohën e nisjes së ftohtë. Futja e gjuhëve jo-JavaScript në këtë mjedis ka penguar më parë kryesisht nga tri çështje:

- **Madhësia e motorit të ekzekutimit**: Gjuhët me mbledhje plehrash (p.sh. Go) zakonisht duhet ta përfshijnë motorin dhe GC-në brenda `.wasm`-it, duke arritur shpesh disa MB; Rust, ndërsa ka madhësi të vogël, kërkon trajtimin e pronësisë dhe kodit lidhës `wasm-bindgen` në logjikën e biznesit.
- **Kostoja e kodimit dhe dekodimit të vargjeve**: Wasm tradicional nuk ka tip origjinal vargjesh; çdo kalim vargjesh mes JS dhe Wasm kërkon shndërrim UTF-8 / UTF-16 dhe kopjim memorie në memorien lineare.
- **Përshtatja e I/O-së asinkrone**: Logjika e skajit mbështetet në masë te `fetch` dhe lidhjet e rrjetit; Wasm sinkron tradicional nuk mund të presë drejtpërdrejt `Promise`-e të JS, ndërsa përdorimi i instrumentimit Asyncify rrit madhësinë e produktit.

MoonBit, bashkë me

- **WasmGC**: Vendosja e objekteve dhe mbledhja e plehrave i përkasin drejtpërdrejt motorit V8 pritës, pa nevojë për paketim të kohëzbatimit brenda `.wasm`.
- **JS String Builtins**: Përmes `wasm:js-string` dhe `wasm:js/string-constants`, `String`-i i MoonBit i përgjigjet drejtpërdrejt objektit të vargut JS në V8, duke realizuar kalim dhe kthim argumentesh pa kopjim.
- **JSPI (JavaScript Promise Integration)**: Përmes `WebAssembly.Suspending` dhe `WebAssembly.promising`, V8 pezullon dhe rikthen grumbullin e thirrjeve Wasm, duke i dhënë mundësi MoonBit të thërrasë API-të asinkrone të pritësit me shkrim sinkron të zakonshëm.

Versionet e hershme të `workerd` nuk i përcillnin opsionet e kompilimit të nevojshme për JS String Builtins kur ngarkonin module statike `.wasm`, çka çoi në dështim të instancimit të moduleve me `wasm:js-string`. Versioni i ri i `workerd` (versioni i verifikuar në këtë artikull `workerd@1.20261216.1` / V8 `16.0.141.12`) shtoi shenjën e përputhshmërisë `wasm_esm_integration_builtins` dhe, njëkohësisht, ofron nativisht JSPI, duke e bërë të mundur që kjo kombinim të funksionojë plotësisht si lokalisht, ashtu edhe në prodhim.

## II. Objektivat

1. Tofret një model minimal i projektit MoonBit `wasm-gc` + `workerd`, i cili mund të zbërthehet dhe ripërdoret drejtpërdrejt.
2. Verifikohet ndërveprimi pa kopjim i `JS String Builtins` me ASCII, kinezisht dhe çifte zëvendësuese Emoji.
3. Verifikohet lidhja përmes JSPI me `fetch`-in asinkron dhe lidhjet dalëse TCP të `cloudflare:sockets`.
4. Sigurohen parametrat e tkurrjes së madhësisë për `moon-wasm-opt`, testet e automatizuara lokale dhe skripti i publikimit përmes Cloudflare API, duke vendosur bazën për paketimin e mëvonshëm të bibliotekave të lidhjes me PostgreSQL / Redis.

## III. Struktura dhe zinxhiri i mjeteve

### Marrëdhëniet e thirrjeve

```mermaid
flowchart TD
    Client["Klienti HTTP (curl / shfletues)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Rrugëzimi HTTP"]
        WasmJS["src/worker/wasm.js — Mbështjellja JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — Moon
        Upstream["src/worker/upstream.js — Lidhja e Shërbimit UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Thirrja e funksionit të eksportuar"| WasmJS
        WasmJS <-->|"String me zero-copy (Built-in-etë të String-ut në JS)"| Wasm
        Wasm -.->|"env.fetch (JSPI pezullim/riaktim)"| Upstream
        Wasm -.->|"env.tcp (JSPI pezullim/riaktim)"| TcpJS
    end

    TcpJS -->|"connect() TCP dalës"| TcpSrv["Shërbim TCP (127.0.0.1:19999 / rrjeti publik)"]
```

`index.js` mbahet përgjegjës për marrjen e kërkesave dhe shpërndarjen e rrugëve, `wasm.js` mbahet përgjegjës për instancimin e `.wasm` dhe ndërtimin e urësimi të aftësive asinkrone përmes JSPI, ndërsa përpunimi i vargjeve dhe bashkimi i rezultateve ekzekutohen në `_build/mooncf.wasm`.

### Lista e direktorisë

**Kodi burimor i MoonBit (`src/`)**

- `src/moon.pkg`: Konfigurimi i paketës rrënjë, deklaron tipin `foreign_library` dhe opsionet e lidhjes `wasm-gc`
- `src/app.mbt`: Eksporton `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` dhe `moon.pkg`, bashkimi i vargjeve dhe analiza Unicode
- `src/fetch/`: `fetch.mbt` dhe `moon.pkg`, importon `env.fetch` dhe kthen përmbledhjen e përgjigjes
- `src/tcp/`: `tcp.mbt` dhe `moon.pkg`, importon `env.tcp` dhe kthen përmbashjen e përgjigjes TCP

**Shtresa e pritësit të Worker-it (`src/worker/`)**

- `src/worker/index.js`: hyrja e `workerd` dhe rrugët HTTP
- `src/worker/wasm.js`: instanton wasm-in dhe mban `fetch` / `tcp` me JSPI
- `src/worker/tcp.js`: implementim i leximit/shkrimit me `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: Worker i lartë me vonesë përmes `scheduler.wait()`

**Konfigurimi dhe shkrimet (directoryt kryesor dhe `lib/`)**

- `workerd.capnp`: konfiguracion lokal i pavarur i `workerd`
- `moon.mod`, `package.json`: lista e moduleve MoonBit dhe varësive të Bun
- `build.js` / `lib/build.js`: kompilon MoonBit, kompreson me `moon-wasm-opt` dhe statistika e madhësisë Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: kontrolli i importeve statike dhe testet e integruara me `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: nisen `workerd` lokal dhe shërbimin TCP echo
- `dist.js` / `lib/cloudflare.js`: ngarkojnë Worker-in përmes API-s së Cloudflare dhe kryejnë verifikim online

### Versionet e zinxhirit të mjeteve

| Mjeti | Versioni |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Katër, hap pas hapi në praktikë

### Hapi 1: Së pari, ekzekutojini

Pas instalimit të varësive, ekzekuto `./test.js` për të konfirmuar se MoonBit, Bun dhe `workerd` bashkëpunojnë siç duhet në mesin lokale:

```sh
bun install
./test.js
```

Pas kalimit të testeve, deli shfaqet si më poshtë:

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

Nëse dëshironi të kërkonit rrugët manualisht, ekzekuto `./dev.js` për të filluar shërbimin lokal. Ky skript dëgjon njëkohësisht `127.0.0.1:8787` (HTTP) dhe `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Më pas mund të përdorni `curl` për të verifikuar interfaqet:

```sh
# gjendja e runtime-it, funksionet e eksportuara dhe mbështetja e JSPI
curl http://127.0.0.1:8787/

# kalim i parametrit në kinezisht, kthen vargun e përgjigjes
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# analiza e vargut me përzierje ASCII, kinezisht dhe Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST tekste me shumë vija round-trip
curl -X POST --data-binary 'line1
Përshëndetje 👋' http://127.0.0.1:8787/echo

# kërkesë asinkrone te interfaqja e vonesës së lartë përmes JSPI
curl 'http://127.0.0.1:8787/fetch'

# kërkesë te shërbimi TCP echo në portin lokal 19999 përmes JSPI dhe connect()
curl 'http://127.0.0.1:8787/tcp'

# dërgim i kërkesës së papërpunuar HTTP/1.0 te example.com:80 përmes TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kodi i deposicionit është gjithashtu i deploy-uar në <https://mooncf-app.5kk.workers.dev/>, duke zëvendësuar `http://127.0.0.1:8787` me adresën online në komandat e mësipërme mund të aksesohet direkt (kufizimet e TCP online shihen në Hapin 4).

### Hapi 2: Kopjim zero i vargjeve (JS String Builtins)

Pa JS String Builtins, shkëmbimi i vargjeve midis JS dhe Wasm kërkon konvertim kodimi dhe kopjim përmes kujtesës lineare. Pas aktivizimit të kësaj veçorie, `String` i MoonBit përfaqëson direkt referencën e vargut JS natyror të V8, dhe kalimi i parametrave, kthimi si dhe bashkimi i vargjeve nuk kopjojnë më kujtesën lineare.

Skedari i konfigurimit i paketës kryesore `src/moon.pkg` është si më poshtë:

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

`foreign_library` tregon se paketa kryesore kompilohet si modul i librarisë për t'u thirrur nga pritësi. Paketat nën `src/text/moon.pkg`, `src/fetch/moon.pkg` dhe `src/tcp/moon.pkg` deklarohen si `pkgtype(kind: "library")` dhe kanë të njëjtat opsione lidhjeje `wasm-gc`.

`src/app.mbt` përdor `#export_name(...)` për të eksportuar funksionin hyrës, ndërsa `src/text/text.mbt` përdor direkt metodat standarde të vargjeve:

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

Kur kalohet `"Hello 世界 👋"`, `/analyze` kthen `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` zë 2 njësi kode UTF-16, prandaj `length()` është `11`, `char_length()` llogaritur sipas pikave të kodit Unicode është `10`, dhe `rev()` nuk e thyen çiftin e proxyeve.

Ana e pritësit duhet të aktivizojë shenjin e kompatibilitetit në `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Nëse mungon ky shen, `workerd` do të trajtojë `wasm:js-string` si import të rregullt, duke çuar në dështim të instantimit.

Duke përdorur `lib/wasm.js` për të çodhur `_build/mooncf.wasm` mund të shihen të gjitha importet statike:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 konstanta globale vargjesh
```

Ndërsa gjatë aksesit `GET /` në `workerd`, `WebAssembly.Module.imports()` kthen vetëm `env`, sepse builtins dhe konstantat e vargjeve ofrohen direkt nga embedder-i.

### Hapi 3: `fetch` asinkrone (JSPI)

`moonbitlang/core/async` aktualisht nuk ka implementim të ciklit të ngjarjeve `wasm-gc`; thirrja e drejtpërdrejtë e `@async.sleep` jep `sleep() is unimplemented on WASM backend`. Ky projekt përdor JSPI për I/O asinkrone: ana e MoonBit mban shkrimin e funksioneve sinkrone, dhe gjatë pritjes V8 pezullon dhe rikthen stivën e thirrjeve Wasm.

Së pari, deklaroni në `src/fetch/fetch.mbt` funksionin e importit të pritësit `env.fetch` me nënshkrim sinkron:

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

Më pas, kryeni mbështjelljen JSPI në `src/worker/wasm.js` të dyja anët: importet asinkrone mbështillen me `WebAssembly.Suspending`, ndërsa hyrjet asinkrone eksportohen me `WebAssembly.promising` si funksion që kthen `Promise`:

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

Për të verifikuar procesin e ndalimit dhe rikthimit, `src/worker/upstream.js` përdor `await scheduler.wait(ms)` për të krijuar vonesë asinkrone reale:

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

Kur kërkohet `/fetch?path=/delay?ms=300&text=...`, V8 hyn në Wasm përmes `fetchSummary`, thërrret `host_fetch` dhe kur godet importin `Suspending`, ndalon kornizën e stakut aktuale; kur `upstream.js` kthen përgjigjen, V8 rikthen kornizën e stakut, vazhdon ekzekutimin e `summarize` dhe në fund realizon `Promise`.

### Hapi 4: TCP nativ (`cloudflare:sockets`)

TCP-ja jashtë ripërdor e njëjtën mekanizëm JSPI. `src/tcp/tcp.mbt` deklaron importin `host_tcp` dhe prish 64 karakteret e para duke kthyer një përmbyllje:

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

`src/worker/tcp.js` thërron `connect()` të Cloudflare Workers për të vendosur lidhjen dhe për të lexuar/shkruar të dhënat e rrjedhës, me kufi maksimal njëherësh `MAX_BYTES = 65536`, dhe në fund mbyll socket-in në `finally`:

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

`src/worker/wasm.js` shton `try/catch` për `tcpExchange`; në rast anomalie lidhjeje, kthen te MoonBit `"TCP_ERROR: <mesazhi gabimi>"`.

Ekzekutimi lokal kërkon leje që `workerd` të ketë akses te loopback-u lokal dhe te rrjeti. `workerd.capnp` konfiguron shërbimin `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

`lib/tcp-server.js` shoqëzuese dëgjon në `127.0.0.1:19999`, pas marrjes së të dhënave kthen `"echo:" + payload` dhe mbyll lidhjen. Testet `/tcp` nën `workerd` të pavarur lokal kalohen të gjitha; llogaria aktuale e testimit në Cloudflare online thërrer `connect()` dhe kthen `TCP_ERROR: proxy request failed`, prandaj `./dist.js` paravazhon verifikimin TCP online si parazgjedhje; mund të detyrohet ekzekutimi me `CF_TEST_TCP=1 ./dist.js`.

### Hapi 5: Optimizimi i madhësisë (`moon-wasm-opt`)

`lib/build.js` thërron `moon-wasm-opt` (Binaryen 125) të përfshirë në zinxhirin e mjetëve MoonBit pas kompilimit `release` për optimizim të dytë:

| Faza | Madhësia |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (ulje 2.2 KB, zvogëlim 35.9%) |
| Pas kompresimit me Brotli | `1.8 KB` |

Urdhri i përdorur është:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Veprimi i parametreve ndahet në tre grupe:

- `--enable-gc --enable-reference-types --enable-multivalue`: aktivizon mbështetjen për WasmGC, llojet e referencave dhe shumë vlera kthimi.
- `-O4 --converge`: optimizimi me nivelin më të lartë, duke itërues derisa madhësia të mos ndryshojë më.
- `--strip-debug --strip-producers --strip-target-features`: heq informacionet e debug-ut dhe segmentet e metadatenave jo-kohe-ekzekutimi.

Ka dy lloje kalimesh që nuk mund të aktivizohen: `--gto` / `--remove-unused-types` / `--type-merging` kërkojnë supozimin `--closed-world` dhe do të dëmtonin modul-librinë me importues pritës; `--minify-imports` do t'i shpreste emrat e importeve, duke e dëmtuar paktin e moduleve dhe lidhjeve të brendshme të `workerd`.

### Hapi 6: Rrugimi, testet dhe publikimi

#### Rrugimi HTTP

| Metoda | Urra | Përshkrimi |
| --- | --- | --- |
| `GET` | `/` | Informacione për kohe-ekzekutimin, eksportet wasm dhe mbështetjen JSPI |
| `GET` | `/hello?name=World` | Vargu i hyrjes përpunohet në MoonBit duke bashkuar përshëndetje, pastaj kthehet |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Gjatësia UTF-16, numri i pikave të kodimit, karakteri i parë, 3 karakterët e parë, rezultati i kthimit mbrapsht |
| `POST` | `/echo` | Vargu i trupit të kërkesës kthehet mbrapsht (jo POST kthen `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit thërron `UPSTREAM.fetch` të lartshëm përmes JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit thërron `cloudflare:sockets` përmes JSPI |
| Të tjerat | Urra të tjera | Kthen `404` `{ error: "not_found" }` |

#### Testet automatike dhe publikimi

`./test.js` përfundon secaktë tre hapa të verifikimit: ndërtimi dhe verifikimi i uljes së madhësisë, kontrolli statik i 5 eksporteve të `wasm:js-string` dhe konstanteve të `wasm:js/string-constants`, ngritja e `workerd` dhe shërbimit echo lokal TCP për të ekzekutuar të gjitha rastet HTTP/JSPI/TCP në `lib/cases.js`.

Deploy-i online kryhet nga `./dist.js` dhe `lib/cloudflare.js` duke thirrur direkt Cloudflare Workers REST API v4, pa nevojë për instalim të `wrangler`. Para deploy-it, eksportoni `CF_ID` dhe `CF_TOKEN` në `~/.config/token/cf.js` (ose përmes `CF_CONFIG` specifikoni shtegun):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token me të drejtë redaktimi për Workers";
```

Pas ekzekutimit të `./dist.js`, skripta ricompilon dhe optimizon `.wasm`, ngjitet `mooncf-upstream` dhe `mooncf-app`, lidh `UPSTREAM`, aktivizon nën-domainet `workers.dev` për të dyja dhe pastaj kryen verifikimin `onlineCases` mbi adresat live.

#### Urdhërat e shpesa

| Urdhërja | Përshkrimi |
| --- | --- |
| `bun install` | Instalon varësitë (përfshirë `workerd`) |
| `./build.js` | Ndërton, optimizon dhe shfaq `.wasm` me madhësinë Brotli |
| `./test.js` | Ekzekuton ndërtimin, importet statike dhe testet e integruara lokale |
| `./dev.js` | Nis `workerd` lokal (`127.0.0.1:8787`) dhe shërbimin TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Bën publikim në Cloudflare dhe ekzekuton verifikimin online |
| `CF_TEST_TCP=1 ./dist.js` | Bën publikim dhe detyron ekzekutimin e verifikimit TCP online |

## Pesë, Planet e radhës

Kjo punë aktuale ka verifikuar mënyrën e bashkëpunimit midis `wasm-gc`, JS String Builtins, JSPI dhe `cloudflare:sockets`; plani i mëvonshëm është ta zgjerojë këtë aftësi në librari të pavarura klientesh PostgreSQL dhe Redis:

1. **Shtresa e transferimit të rrjedhjes së bajteve (`mooncf/socket`)**: Të kthesh kërkesën e vetme tekste aktuale në një urë leximi/shkrimi për rrjedhje binare bajtesh me lidhje të zgjatuar (`Bytes` / `Uint8Array`), me mbështetje për `secureTransport: "off" | "on" | "starttls"`, ngritjen `socket.startTls()` dhe trajtimin e kufijve të kohës.
2. **Klienti Redis (`mooncf/redis`)**: Implementim me MoonBit të pastër për analiza dhe kodim të rrjedhshëm RESP2 / RESP3, me mbështetje për `AUTH` / `HELLO`, komandat e shpesa KV/Hash/List/ZSet, Pipeline dhe `MULTI` / `EXEC`.
3. **Klienti PostgreSQL (`mooncf/pg`)**: Implementim me MoonBit të pastër për Wire Protocol v3, përfshirë `SSLRequest`, `StartupMessage`, autentifikimin Cleartext / MD5 / SCRAM-SHA-256, pyetjet e parametraizuara Simple/Extended Query, transaksionet dhe shifrzimin e tipeve të shpesa.

## Gjashtë, Materiali referues

- [Blogu zyrtar i MoonBit: Shpjegim i mbështetjes së JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Dokumentacioni zyrtar i MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Depozita e propozimit WebAssembly GC](https://github.com/WebAssembly/gc)
- [Propozimi WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Propozimi WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blogu zyrtar i V8: Paraqitja e API-së WebAssembly JSPI](https://v8.dev/blog/jspi)
- [Depozita me burim të hapur e Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentacioni Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentacioni Cloudflare Workers: Flags të përshtatshmërisë](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Adresi i demonstrimit online të mooncf](https://mooncf-app.5kk.workers.dev/)
