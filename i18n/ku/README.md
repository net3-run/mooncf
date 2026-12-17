# mooncf

Projeya pratîkî ya herî biçûk a MoonBit `wasm-gc` û `workerd`-ê serbixwe. Niha rêya HTTP, zincîra sifir-kopî ya JS String Builtins, `fetch`-a asînkron a JSPI û girêdana TCP ya `cloudflare:sockets` xebat dike; piştî optimîzasyonê qebareya `.wasm` 4.0 KB ye (bi sîstûna Brotli 1.8 KB).

Li ser vê bingehê, gavê paşê yê projeyê li ser bingeha `connect()` ya Cloudflare bibliyotekên girêdana xwerû yên PostgreSQL (Wire Protocol v3) û Redis (RESP2 / RESP3) ji bo bikaranîna MoonBit `wasm-gc` çêdike.

## I. Paşgira

Cloudflare Workers û runtime-a veavakirî `workerd` li ser V8 Isolatan dixebitin; sînorkirinên hişk li ser qebareya pakêta skriptê û dema destpêka sar heye. Di navgîna wi de zimanên ne-JavaScriptê bînin nav, ji bo demekê sereke li ser sê tiştan rawestiya:

- **Qebareya Runtime**: Zimanên bi veavakirina zibilê (mînak Go) bi gelemperî runtime û GC-yê bi hev re dikevin nav `.wasm`, qebare carinan digihêje çend MB; Rust qebareya wê biçûk e, lê di lojîka kargiriyê de divê xwedîtiya û glue ya `wasm-bindgen` bihesibirin.
- **Lutkeya koder-kirina zincîran**: Wasm-a kevneşopî cureyî zincîra xwerû nîne; her carê ku JS û Wasm zincîran bi hev re didin hev, di bîra xêzikî de guherîna UTF-8 / UTF-16 û kopiyakirina bîrê çêdibe.
- **Girêdana I/O-yê asînkron**: Lojîka kermê gelek caran li ser `fetch` û girêdanên torê bawerî dike; Wasm-a hevgirtî ya kevneşopî nikare rasterast li benda `Promise`-a JS bisekine, veguherandina ber bi Asyncify ve jî dîsa qebareya hilberê mezin dike.

MoonBit bi sê taybetmendiyan ên WebAssembly bi hev re van sê cure pirsan çareser dike:

- **WasmGC**: Rêxistina objektan û veavakirina zibilê rasterast ji bo motorê V8-ê xweberekê tê kirin; pêdivî bi baskirina runtime di `.wasm` de tune ye.
- **JS String Builtins**: Bi `wasm:js-string` û `wasm:js/string-constants`, `String`-a MoonBit rasterast bi objektên zincîra JS di V8 de ve tê girêdan; zincîra sifir-kopî ya veguhastin û vegerandinê çêdibe.
- **JSPI (Yekbûna Promise ya JavaScript)**: Bi `WebAssembly.Suspending` û `WebAssembly.promising`, V8 stacka bêjandina Wasm digire û dubare dike; wisa MoonBit dikare bi nivîsîna hevgirtî ya asayî API-yên asînkron ên xweberekê bixebitîne.

`workerd`-a destpêkê dema modûla `.wasm`-a statîk bar dikir, vebijarkên kompîlasyona ji bo JS String Builtins nadin; wisa instancekirina modûla bi `wasm:js-string`-ê têk çû. `workerd`-a nû (versiyona tê texmîn kirin di vê gotinê de `workerd@1.20261216.1` / V8 `16.0.141.12`) nîşana hevgirtî ya `wasm_esm_integration_builtins` zêde kiriye û di heman demê de JSPI-yê xwerû pêşkêş dike; wisa ev komîn dikare li nav xwe û li ser torê bi tevahî bixebite.

## II. Arman

1. Mifteyek projeya herî biçûk a MoonBit `wasm-gc` + `workerd` ya ku dikare rasterast were perçeqandin û dîsa were bikarhatin pêşkêş bike.
2. Têkiliya sifir-kopî ya `JS String Builtins` li ser ASCII, Çînî û cûpên proxy yên Emoji bi ceribandinê diyar bike.
3. Girêdana TCP-ya derve ya asînkron `fetch` û `cloudflare:sockets` bi koka JSPI bi ceribandinê diyar bike.
4. Parametrên qutkirina qebareya `moon-wasm-opt`, testên otomatîk ên navxweyî û skriptên belavkirina Cloudflare API peyda bike; bingeha ji bo nîv-girêdana bibliyoteka girêdanên PostgreSQL / Redis ya paşê de çê bike.

## III. Pêkhate û Zincîra Astengî

### Têkiliyên Bêjandinê

```mermaid
flowchart TD
    Client["HTTP Client (curl / gerok)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Rêya HTTP"]
        WasmJS["src/worker/wasm.js — Pakêkirina JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — Girêdana Xizmeta UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Bêjandina fonksiyonên derve"| WasmJS
        WasmJS <-->|"String-a sifir-kopî (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI girtin / vegerandin)"| Upstream
        Wasm -.->|"env.tcp (JSPI girtin / vegerandin)"| TcpJS
    end

    TcpJS -->|"connect() TCP-ya derve"| TcpSrv["Xizmeta TCP (127.0.0.1:19999 / tora publik)"]
```

`index.js` berpirsiyar e ji bo wergirtina daxwazan û belavkirina rêyan; `wasm.js` berpirsiyar e ji bo instancekirina `.wasm` û bi JSPI ve girêdana hêzên asînkron; pêvajoya zincîran û komkirina encaman di `_build/mooncf.wasm` de dixebitin.

### Lîsteya Rêxistina Pelan

**Çavkanîya MoonBit (`src/`)**

- `src/moon.pkg`: Rêxistina baskê kokê; cureyî `foreign_library` û vebijarkên girêdana `wasm-gc` diyar dike
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` derdixe
- `src/text/`: `text.mbt` û `moon.pkg`; girêdana zincîran û şertkirina Unicode
- `src/fetch/`: `fetch.mbt` û `moon.pkg`; barkirina `env.fetch` û vegerandina kurtiya bersivê
- `src/tcp/`：`tcp.mbt` û `moon.pkg`，`env.tcp` impor dike û kurtasiya bersiva TCP vedigerîne

**Qata mêvandar a Workeran（`src/worker/`）**

- `src/worker/index.js`：xala destpêkê ya `workerd` û rêçên HTTP
- `src/worker/wasm.js`：instansiyona wasm û pêçandina `fetch` / `tcp` bi JSPI
- `src/worker/tcp.js`：pêkanîna xwendin û nivîsandina `connect()` ya `cloudflare:sockets`
- `src/worker/upstream.js`：Workera jorîn bi derengiya `scheduler.wait()`

**Konfîgurasyon û skript（peldanka kokê û `lib/`）**

- `workerd.capnp`：konfîgurasyona herêmî ya serbixwe ya `workerd`
- `moon.mod`、`package.json`：lîsteya modulên MoonBit û girêdayiyên Bun
- `build.js` / `lib/build.js`：kompîlasyona MoonBit、kêmkirina bi `moon-wasm-opt` û statîstîkên mezinahiyê yên Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：kontrolkirina importên statîk û ceribandinên entegre yên `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：destpêkirina `workerd`a herêmî û xizmeta echo ya TCP
- `dist.js` / `lib/cloudflare.js`：barkirina Workerê bi API-ya Cloudflare û piştrastkirina serhêl

### Guhertoyên zincîra amûran

| Amûr | Guhertoy |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Çar、Gav bi gav dest pê bike

### Gava 1：Pêşî bixebitîne

Piştî sazkirina girêdayiyan `./test.js` bixebitîne û piştrast bike ku MoonBit、Bun û `workerd`a herêmî hemû bi awayekî normal bi hev re dixebitin：

```sh
bun install
./test.js
```

Piştî serkeftina ceribandinê encam wiha derdikeve：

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

Heke hûn bixwazin bi destan daxwazên her rêçê bikin，dikarin `./dev.js` bixebitînin da ku xizmeta herêmî dest pê bike。Ev skript hem `127.0.0.1:8787`（HTTP）û hem jî `127.0.0.1:19999`（echo ya TCP）şopîne：

```sh
./dev.js
```

Paşê hûn dikarin bi `curl` interfeysan piştrast bikin：

```sh
# Rewşa dema xebitandinê、fonksiyonên derxistî û piştgiriya JSPI
curl http://127.0.0.1:8787/

# Parametreke bi Çînî dişîne û rêzikeke silavê vedigerîne
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analîza rêzeyê ku ASCII, Çînî û Emojiyan têkiliyê de
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Gera navî ya metna pir-hevî ya POST
curl -X POST --data-binary 'line1
Silav 👋' http://127.0.0.1:8787/echo

# Xwestina asînkron a navgihê derengmayî ya jorîn bi JSPI
curl 'http://127.0.0.1:8787/fetch'

# Xwestina xizmeta echo ya TCP ya herêmî li pirta 19999 bi JSPI û connect()
curl 'http://127.0.0.1:8787/tcp'

# Şandina xwestina bingehîn a HTTP/1.0 ber bi example.com:80 ve bi TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Koda depoyê jî li <https://mooncf-app.5kk.workers.dev/> hatiye bicihkirin; tenê `http://127.0.0.1:8787` di fermanên jorîn de bi navnîşa serhêl biguherînin da ku rasterast bigihîjin (ji bo sînordariyên TCP yên serhêl, gavê 4an bibînin).

### Gavê 2: Kopîkirina sifir a rêzeyan (JS String Builtins)

Dema JS String Builtins tune bin, danûstandina rêzeyan di navbera JS û Wasm de hewcedarî veguherandina şîfrekirinê û kopîkirinê bi bîra xêzî ye. Piştî vekirina vê taybetmendiyê, `String` a MoonBit rasterast wek referansa rêzeya xwerû ya JS ya V8 tê, û ne parametreyên fonksiyonê, ne vegerandin, ne jî pêvekirina rêzeyan bîra xêzî nakopîne.

Fîla konfîgurasyonê ya pakêta kokê `src/moon.pkg` wiha ye:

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

`foreign_library` nîşan dide ku pakêta kokê wek modûla pirtûkxanê tê kompîlkirin da ku ji aliyê host ve were xwestin. Pakêtên bin `src/text/moon.pkg`, `src/fetch/moon.pkg` û `src/tcp/moon.pkg` wek `pkgtype(kind: "library")` têne ragihandin, û vebijarkên girêdanê yên `wasm-gc` yên heman têne danîn.

`src/app.mbt` bi `#export_name(...)` fonksiyona destpêkê derdixe, `src/text/text.mbt` jî rasterast rêbazên standard ên rêzeyan bikar tîne:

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

Dema `"Hello 世界 👋"` tê şandin, `/analyze` encama `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` vedigerîne. Emoji `👋` 2 yekeyên kodê yên UTF-16 digire, ji ber vê yekê `length()` dibe `11`, `char_length()` ku li gorî xalên kodê yên Unicode tê hesibandin dibe `10`, û `rev()` jî cûdê proxyyan xerab nake.

Aliyê hostê divê nîşana hevberiyê di `workerd.capnp` de veke:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Heke ev nîşan tune be, `workerd` dê `wasm:js-string` wek importeke asayî bigere, ku dibe sedema têkçûna mîhengkirinê.

Bi `lib/wasm.js` analîzkirina `_build/mooncf.wasm` hemû importên statîk nîşan dide:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globalên sabîtên rêzeyê
```

Lê dema ku di dema xebatandina `workerd` de `GET /` tê gihîştin, `WebAssembly.Module.imports()` tenê `env` vedigere, ji ber ku builtins û sabîtên rêzeyê ji aliyê embedder ve rasterast tên peyda kirin.

### Gava 3: `fetch` a asînkron (JSPI)

`moonbitlang/core/async` niha sepandina çerxa bûyerê ya `wasm-gc` tune ye; bangkirina rasterast a `@async.sleep` xeletiya `sleep() is unimplemented on WASM backend` dide. Ev proje JSPI bikar tîne da ku I/O ya asînkron bike: aliyê MoonBit awayê nivîsandina fonksiyonên sinkron diparêze, û di dema çavekirinê de V8 staka bangkirina Wasm sekinîne û ji nû ve dest pê dike.

Pêşî di `src/fetch/fetch.mbt` de fonksiyona importê xwe `env.fetch` bi îmzeya hevgirêj rave bike:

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

Paşê li her du aliyên `src/worker/wasm.js` pakêkên JSPI amade bike: importên asynchron bi `WebAssembly.Suspending` pak bike, vebûnên asynchron bi `WebAssembly.promising` wekî fonksiyonên ku `Promise` vedigerandin export bike:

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

Ji bo piştrastkirina pêvajoya gûhanîn û vegerandinê, `src/worker/upstream.js` bi karanîna `await scheduler.wait(ms)` derengdaniya asynchron a rastîn ava dike:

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

Dema daxwaza `/fetch?path=/delay?ms=300&text=...` tê kirin, V8 bi rêya `fetchSummary` têkeve Wasm, `host_fetch` dipirêze û bigihîje importê `Suspending` ê heyatîya frame-a heyî ya stackê di nîvê de radiestîne; dema bersiva `upstream.js` dibe, V8 frameyê vegerîne, `summarize` berdewam dike û di dawiyê de `Promise` temam dike.

### Gava 4: TCP-a xwerû (`cloudflare:sockets`)

TCP-ya derketinê heman mekanîzmayê JSPI dubare bikar tîne. `src/tcp/tcp.mbt` importê `host_tcp` rave dike û 64 pîvayên yekem wekî kurtasî vedigerîne:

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

`src/worker/tcp.js` `connect()` a Cloudflare Workers dipirêze da ku girêdanê ava bike û daneyên pelê bixwîne/bikar bîne, sînorê xwendina yekcarî `MAX_BYTES = 65536` e, di dawî de di `finally` de socketê dibe:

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

`src/worker/wasm.js` li `tcpExchange` `try/catch` zede dike; dema xerabîya girêdanê rûbide, `"TCP_ERROR: <agahîya xerabîyê>"` vedigere MoonBit.

Ji bo çalakkirina herêmî, `workerd` divê karibe bigihîje loopback û torê. `workerd.capnp` xizmeta `internet` saz dike:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

`lib/tcp-server.js` ya hevgirê `127.0.0.1:19999` guhdarî dike, dema daneyan werdigire `"echo:" + payload` dinivîse û girêdanê dibe. Di bin `workerd` a serbixwe ya herêmî de hemû testên `/tcp` derbas dibin; hesabê testê a niha dema li ser Cloudflare ya serhêl `connect()` dixwîne `TCP_ERROR: proxy request failed` vedigerîne, ji ber vê `./dist.js` bi bingehîn kontrola TCP ya serhêl radije, bi `CF_TEST_TCP=1 ./dist.js` tê kirin.

### Gava 5: Optîmîzasyona qebaxê (`moon-wasm-opt`)

`lib/build.js` piştî kompîlasyona `release` `moon-wasm-opt` (Binaryen 125) ya di nav alavên MoonBit de dipirêze ji bo optîmîzasyona duyem:

| Pêş | Mezinahî |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (kêmî 2.2 KB, dabeş 35.9%) |
| Piştî pêçana Brotli | `1.8 KB` |

Fermanên bikarhatî wiha ne:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Tevgirîya parametran di sê koman de dabeş bûne:

- `--enable-gc --enable-reference-types --enable-multivalue`: piştgiriya WasmGC, cureyên referansê û pir-nirxgirtinê vedike.
- `-O4 --converge`: asta herî bilind a optîmîzasyonê û iterasyon heya ku qebax nabe.
- `--strip-debug --strip-producers --strip-target-features`: agahiyên debugê û perçeyên metadaneya ne-runtime derdixe.

Du cure pass nayên bikar anîn: `--gto` / `--remove-unused-types` / `--type-merging` hewcdariya `--closed-world` heye, ku modûlên kargehê yên bi `imports` ê xwe de xerab dike; `--minify-imports` navên importan biguherîne, ku têfêkiya modûl û girêdana bingehîn a `workerd` xerab dike.

### Gava 6: Rêberkirin, Test û Belavkirin

#### Rêya HTTP

| Rêbûn | Rê | Ravekirin |
| --- | --- | --- |
| `GET` | `/` | Agahiyên runtime, wasm exports û piştgiriya JSPI |
| `GET` | `/hello?name=World` | Rêz dibe MoonBit, salavnameyê dîvê û vedigere |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Dirêjîya UTF-16, hejmarê code pointan, pîvana yekem, sê pîvayên yekem, encama berevajî |
| `POST` | `/echo` | Rêzê laşê daxwazê dîvê û vedigere (ne POST `405` vedigere) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit bi JSPI ve `UPSTREAM.fetch` ya jor ve dipirêze |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit bi JSPI ve `cloudflare:sockets` dipirêze |
| Dîsa | Rêyên din | `404` `{ error: "not_found" }` vedigere |

#### Testa otomatîk û belavkirin

`./test.js` sê gavên piştrastkirinê bi rêzê temam dike: avakirin û piştrastkirina kêmîna qebaxê, kontrola statîk a 5 exportên `wasm:js-string` û domderyên `wasm:js/string-constants`, destpêkirina `workerd` û xizmeta TCP echo ya herêmî û meşandina hemû testên HTTP/JSPI/TCP yên di `lib/cases.js` de.

Depokirina serhêl bi `./dist.js` û `lib/cloudflare.js` rasterast Cloudflare Workers REST API v4 dipirêze, pêdivî bi sazkirina `wrangler` tune ye. Beriya depokirinê di `~/.config/token/cf.js` de (an bi rêya `CF_CONFIG` rêzê diyar kirin) `CF_ID` û `CF_TOKEN` derxîne:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token a bi destûra guherandina Workers";
```

Pêşî mezkirina `./dist.js`, skripta dê `.wasm` dîsa bike derxistin û optimizekirin, `mooncf-upstream` û `mooncf-app` bike ser û `UPSTREAM` bide girêdan, binavên bin-domeyên `workers.dev` ji bo her du vebike, paşê li ser navbera online `onlineCases` testê lê bike.

#### Fermandarên gelemperî

| Fermandar | Ravekirin |
| --- | --- |
| `bun install` | Danîna girêdayî (di nav de `workerd`) |
| `./build.js` | Avakirin, optimizekirin û derxistina `.wasm` û mezinahiya Brotli |
| `./test.js` | Lîstina avakirin, static imports û testên entegreya herêmî |
| `./dev.js` | Destpêkirina `workerd` a herêmî (`127.0.0.1:8787`) û xizmeta TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Weşandina li Cloudflare û lîstina tesîsên online |
| `CF_TEST_TCP=1 ./dist.js` | Weşandin û lîstina erênî ya tesîsa TCP ya online |

## Pênc, Plana Pêngava Din

Projeya niha awayê hevbûna `wasm-gc`, JS String Builtins, JSPI û `cloudflare:sockets` tesîs kir. Plana paşê li ser bingeha vê yekê, hêzê veguherîne kitiyeberiyên serbixwe yên PostgreSQL û Redis:

1. **Serehiya veguhastina rêze-bytî (`mooncf/socket`)**: Pêşxistina bixweberiya nûsîna tekaxî ya niha bi xwendin/nivîsîna pira ya rêze-bytî ya dirêj (`Bytes` / `Uint8Array`), piştgiriya `secureTransport: "off" | "on" | "starttls"`, nûbûna `socket.startTls()` û derbasya derbasbûnê.
2. **Kît-xwendina Redis (`mooncf/redis`)**: Bi MoonBit a xwerû, analîz û kodkirina rêzekî ya RESP2 / RESP3, piştgiriya `AUTH` / `HELLO`, fermonên gelemperî yên KV/Hash/List/ZSet, Pipeline û `MULTI` / `EXEC`.
3. **Kît-xwendina PostgreSQL (`mooncf/pg`)**: Bi MoonBit a xwerû, Wire Protocol v3, navxweyî `SSLRequest`, `StartupMessage`, nasnameya Cleartext / MD5 / SCRAM-SHA-256, pirsên parametre-kirî yên Simple/Extended Query, veqetandin û derxistina cureyên gelemperî.

## Şeş, Çavkanî

- [Blokayê fermî ya MoonBit: Ravekirina piştgiriya JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Dokûmanên fermî yên MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Bêhera pêşniha ya WebAssembly GC](https://github.com/WebAssembly/gc)
- [Pêşniha ya WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Pêşniha ya WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blokayê fermî ya V8: Raverandîna API ya WebAssembly JSPI](https://v8.dev/blog/jspi)
- [Bêhera vekirî ya Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokûmanên Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokûmanên Cloudflare Workers: Nîşaneyên Lihevhatinê](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Navbûna pêşandîna online ya mooncf](https://mooncf-app.5kk.workers.dev/)
