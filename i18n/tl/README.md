# mooncf

Minimong praktikal na proyekto ng MoonBit `wasm-gc` na may indibidwal na `workerd`. Kasalukuyang gumagana na ang HTTP routing, zero-copy na string gamit ang JS String Builtins, asynchronous na `fetch` gamit ang JSPI, at TCP connection gamit ang `cloudflare:sockets`; pagkatapos ng optimisasyon, 4.0 KB ang laki ng `.wasm` (1.8 KB pagkatapos ng Brotli compression).

Mula sa baseline na ito, susunod na gagawin ng proyekto ang pag-encapsulate ng native connection library para sa PostgreSQL (Wire Protocol v3) at Redis (RESP2 / RESP3) gamit ang Cloudflare `connect()`, na gagamitan ng MoonBit `wasm-gc`.

## I. Background

Tumatakbo ang Cloudflare Workers at ang open-source runtime nitong `workerd` sa mga V8 Isolates, na may mahigpit na limitasyon sa laki ng script package at oras ng cold start. Sa ganitong kapaligiran, ang pag-introduce ng non-JavaScript language ay dating nahahadlangan pangunahin sa tatlong bagay:

- **Laki ng runtime**: Ang mga wikang may garbage collection (hal. Go) ay karaniwang kailangang i-bundle ang runtime at GC sa `.wasm`, kaya madalas umabot sa ilang MB ang laki; mas maliit ang Rust, ngunit sa business logic, kailangan pa ring harapin ang ownership at ang `wasm-bindgen` glue code.
- **String encode/decode overhead**: Walang native na string type ang tradisyonal na Wasm, kaya sa bawat pagpasa ng string sa pagitan ng JS at Wasm, kailangang mag-convert ng UTF-8 / UTF-16 at mag-copy ng memorya sa linear memory.
- **Asynchronous I/O adaptation**: Malaki ang pagdepende ng edge logic sa `fetch` at network connection; hindi direktang makapaghihintay ang tradisyonal na synchronous Wasm sa mga JS `Promise`, at ang paggamit naman ng Asyncify instrumentation ay nagpapalaki pa sa output.

Tinutugasan nang sabay ng MoonBit ang tatlong kalabang isyu gamit ang tatlong WebAssembly feature:

- **WasmGC**: Ang object layout at garbage collection ay tinatanggap direktang ng host V8 engine, kaya hindi na kailangang i-package ang runtime sa `.wasm`.
- **JS String Builtins**: Sa pamamagitan ng `wasm:js-string` at `wasm:js/string-constants`, direktang tumutugma ang MoonBit `String` sa JS string object sa V8, kaya zero-copy ang parameter passing at return
- **JSPI (JavaScript Promise Integration)**: Sa pamamagitan ng `WebAssembly.Suspending` at `WebAssembly.promising`, sinuspinde at ibinubunyaga ng V8 ang Wasm call stack, kaya't maaaring tumawag ang MoonBit sa mga asynchronous API ng host gamit ang ordinaryong synchronous na pagsulat.

Noong una, hindi ipinapasa ng `workerd` ang mga kinakailangang compile option para sa JS String Builtins kapag naglo-load ng static na `.wasm` module, kaya't nabibigo ang pag-instantiate ng mga module na may `wasm:js-string`. Sa bago ng `workerd` (ang bersyong napatunayan sa artikulong ito: `workerd@1.20261216.1` / V8 `16.0.141.12`), idinagdag ang `wasm_esm_integration_builtins` compatibility flag, at kasabay nito ay mayroon nang native na JSPI, kaya't maaaring ganap na gumana ang kombinasyong ito sa lokal at online.

## II. Mga Layunin

1. Magbigay ng isang pinakamaliit na engineering template para sa MoonBit `wasm-gc` + `workerd` na direktang maaaring buwagin at gamitin muli.
2. Patunayan ang zero-copy interoperability ng `JS String Builtins` sa ASCII, Chinese, at mga Emoji surrogate pair.
3. Patunayan ang pag-bridge sa asynchronous `fetch` at outbound TCP connection ng `cloudflare:sockets` gamit ang JSPI.
4. Ibigay ang mga size optimization parameter para sa `moon-wasm-opt`, lokal na automated test, at Cloudflare API deploy script, upang maghanda para sa susunod na pag-encapsulate ng PostgreSQL / Redis connection library.

## III. Istraktura at Toolchain

### Relasyon ng Tawag

```mermaid
flowchart TD
    Client["HTTP Client (curl / browser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP routing"]
        WasmJS["src/worker/wasm.js — JSPI wrapper (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Tinatawag ang exported function"| WasmJS
        WasmJS <-->|"Zero-copy String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspend/resume)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspend/resume)"| TcpJS
    end

    TcpJS -->|"connect() outbound TCP"| TcpSrv["TCP service (127.0.0.1:19999 / public network)"]
```

Ang `index.js` ay responsable sa pagtanggap ng mga request at pag-distribute ng routing; ang `wasm.js` naman ay responsable sa pag-instantiate ng `.wasm` at pag-bridge sa mga asynchronous capability gamit ang JSPI. Ang string processing at pagbuo ng resulta ay tumatakbo sa loob ng `_build/mooncf.wasm`.

### Listahan ng mga Direktoryo

**Source code ng MoonBit (`src/`)**

- `src/moon.pkg`: Konfigurasyon ng root package, nagdedeklara ng `foreign_library` type at mga link option para sa `wasm-gc`
- `src/app.mbt`: Nag-e-export ng `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` at `moon.pkg`, para sa string concatenation at Unicode analysis
- `src/fetch/`: `fetch.mbt` at `moon.pkg`, nag-i-import ng `env.fetch` at nagbabalik ng response summary
- `src/tcp/`: `tcp.mbt` at `moon.pkg`, nag-iimport ng `env.tcp` at bumubalik ng TCP response summary

**Worker host layer (`src/worker/`)**

- `src/worker/index.js`: entry ng `workerd` at HTTP routing
- `src/worker/wasm.js`: inisensiyang wasm, at ginagawa ang `fetch` / `tcp` gamit ang JSPI
- `src/worker/tcp.js`: implementasyon ng pagbasa at pagsulat sa `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: upstream Worker na may `scheduler.wait()` delay

**Konfigurasyon at script (root directory at `lib/`)**

- `workerd.capnp`: standalone `workerd` configuration sa local
- `moon.mod`, `package.json`: MoonBit module at listahan ng Bun dependencies
- `build.js` / `lib/build.js`: pagkoompile ng MoonBit, `moon-wasm-opt` compression, at Brotli size statistics
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: static imports check at `workerd` integration test
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: pagpapaandar ng local na `workerd` at TCP echo service
- `dist.js` / `lib/cloudflare.js`: pag-upload ng Worker sa pamamagitan ng Cloudflare API at pagbuo ng online verification

### Mga bersyon ng toolchain

| Kagamitan | Bersyon |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Apat, Hakbang-hakbang na pagsimula

### Hakbang 1: Paghahanap ng pagtaas ng serbisyo

Pagkatapos mag-install ng mga dependencies, pumunta ng `./test.js` at siguraduhing ang local na MoonBit, Bun, at `workerd` ay magkakasabay ngayos:

```sh
bun install
./test.js
```

Kapag pumasa ang test, ang output ay ganito:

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

Kung nais mong manu-manong mag-query ng mga route, maaari mong patawerin ang `./dev.js` upang i-launch ang local na serbisyo. Ang script na ito ay mag-monitor din sa `127.0.0.1:8787` (HTTP) at `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Pagkatapos, maaari mong gamitin ang `curl` upang i-verify ang mga endpoint:

```sh
# Runtime, mga exported function, at status ng suporta sa JSPI
curl http://127.0.0.1:8787/

# Ipasok ang Chinese na parameter, ibalik ang greeting string
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Pagsusuri ng string na nakalamang ASCII, Chinese, at Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Pag-POST ng multi-line na teksto para sa roundtrip
curl -X POST --data-binary 'line1
Kamusta 👋' http://127.0.0.1:8787/echo

# Asynchronous na request sa upstream delayed na endpoint gamit ang JSPI
curl 'http://127.0.0.1:8787/fetch'

# Request sa local na TCP echo service sa port 19999 gamit ang JSPI at connect()
curl 'http://127.0.0.1:8787/tcp'

# Ipadala ang raw HTTP/1.0 request sa example.com:80 gamit ang TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Ang code ng repository ay nakadeploy na rin sa <https://mooncf-app.5kk.workers.dev/>, palitan ang `http://127.0.0.1:8787` sa mga nabanggit na command sa online na address upang makadireksang i-access (ang mga limitasyon ng online na TCP ay nakita sa Hakbang 4).

### Hakbang 2: Zero-copy ng string (JS String Builtins)

Kapag walang JS String Builtins, ang pagpapalit ng mga string sa pagitan ng JS at Wasm ay nangangailangan ng encoding conversion at replication sa pamamagitan ng linear memory. Kapag naka-on ang feature na ito, ang `String` ng MoonBit ay direktang kumakatawan sa native JS string reference ng V8, at ang pagpasa ng parameters, pagbabalik, at pagpapalo ng string ay hindi na nangangailangan ng pag-copy ng linear memory.

Ang root package configuration file `src/moon.pkg` ay ganito:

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

Ang `foreign_library` ay nangangahulugang ang root package ay koompile bilang library module para sa host. Ang mga sub-package na `src/text/moon.pkg`, `src/fetch/moon.pkg`, at `src/tcp/moon.pkg` ay nakadeklara bilang `pkgtype(kind: "library")`, at ang parehong `wasm-gc` link options ang nakakonfigure.

Ang `src/app.mbt` ay gumagamit ng `#export_name(...)` upang i-export ang entry function, at ang `src/text/text.mbt` ay direktang gumagamit ng standard na string methods:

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

Kapag pinasok ang `"Hello 世界 👋"`, ang `/analyze` ay bumabalik ng `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Ang emoji `👋` ay sumasakop sa 2 na UTF-16 code units, kaya ang `length()` ay `11`, at ang `char_length()` na nagbubugbo ayon sa Unicode code points ay `10`, at ang `rev()` ay hindi rin napapaguba ang mga surrogate pair.

Sa host side, kailangang i-enable ang compatibility flag sa `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Kapag kulang ang flag na iyan, ang `workerd` ay tatalagaan ang `wasm:js-string` bilang ordinaryong import lookup, na magiging sanhi ng pagkabigo sa instantiation.

Gamit ang `lib/wasm.js` para i-parse ang `_build/mooncf.wasm`, makikita ang lahat ng static imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 na string constant na global
```

Samantalang sa `workerd` runtime sa pag-access ng `GET /`, ang `WebAssembly.Module.imports()` ay babalik lamang ng `env`, dahil ang builtins at string constants ay direktang inibigay na ng embedder.

### Hakbang 3: Asynchronous na `fetch` (JSPI)

Walang `wasm-gc` event loop implementation pa ang `moonbitlang/core/async` ngayon, at ang direktang pagtawag sa `@async.sleep` ay magpapatalim ng `sleep() is unimplemented on WASM backend`. Ginagamit ng proyekto na ito ang JSPI upang i-connect ang asynchronous na I/O: ang MoonBit side ay nananatiling synchronous function na istilo, habang ang paghihintay ay ina-suspend at pinapaunlad ng V8 ang Wasm call stack.

Muna, sa `src/fetch/fetch.mbt`, ideklara ang host import function na `env.fetch` ayon sa naka-sync na signature:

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

Pagkatapos, sa `src/worker/wasm.js`, maganda ang JSPI wrapper sa magkabilang gilid: i-wrap ang asynchronous import gamit ang `WebAssembly.Suspending`, at i-export ang asynchronous entry point gamit ang `WebAssembly.promising` bilang isang function na nagbabalik ng `Promise`:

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

Para ma-verify ang proseso ng pag-suspend at pag-resume, gumamit ang `src/worker/upstream.js` ng `await scheduler.wait(ms)` para lumikha ng tunay na asynchronous delay:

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

Kapag hiniling ang `/fetch?path=/delay?ms=300&text=...`, pumasok ang V8 sa Wasm sa pamamagitan ng `fetchSummary`, tinawag ang `host_fetch`, at pagdating sa `Suspending` import ay isinasuspend ang kasalukuyang stack frame; kapag nagbalik na ang tugon mula sa `upstream.js`, ibinabalik ng V8 ang stack frame, ipinagpapatuloy ang pag-execute ng `summarize`, at sa huli ay tinutupad ang `Promise`.

### Hakbang 4: Native TCP (`cloudflare:sockets`)

Ang outbound TCP ay gumagamit din ng parehong JSPI mechanism. Sa `src/tcp/tcp.mbt`, ideklara ang `host_tcp` import at kunin ang unang 64 na character para ibalik bilang summary:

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

Tinatawag ng `src/worker/tcp.js` ang `connect()` ng Cloudflare Workers para magtayo ng koneksyon at magbasa/magsulat ng stream data. Ang limitasyon sa isang beses na pagbasa ay `MAX_BYTES = 65536`, at sa pagtatapos ay isasara ang socket sa loob ng `finally`:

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

Nagdagdag ang `src/worker/wasm.js` ng `try/catch` sa `tcpExchange`. Kapag may exception sa koneksyon, ibinabalik nito sa MoonBit ang `"TCP_ERROR: <mensahe ng error>"`.

Para sa lokal na pagpapakita, kailangang payagan ang `workerd` na ma-access ang local loopback at network. Naka-configure ang `workerd.capnp` para sa `internet` service:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Ang kaakibat na `lib/tcp-server.js` ay nakikinig sa `127.0.0.1:19999`; pagkatanggap ng data, ibinabalik nito ang `"echo:" + payload` at isinasara ang koneksyon. Sa lokal na hiwalay na `workerd`, napaso ang lahat ng `/tcp` test; ngunit sa kasalukuyang test account, kapag isinasagawa ang `connect()` sa live na Cloudflare, nagbabalik nito ang `TCP_ERROR: proxy request failed`. Dahil dito, nilalaktawan ng `./dist.js` ang online na TCP validation bilang default, puwede itong piliting patakbuhin gamit ang `CF_TEST_TCP=1 ./dist.js`.

### Hakbang 5: Pag-optimize ng laki ng file (`moon-wasm-opt`)

Pagkatapos ng `release` build, tinatawag ng `lib/build.js` ang `moon-wasm-opt` (Binaryen 125) na kasama sa MoonBit toolchain para sa pangalawang optimization:

| Yugto | Laki |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (bawas na 2.2 KB, 35.9% na pagbaba) |
| Pagkatapos ng Brotli compression | `1.8 KB` |

Ang mga ginamit na command ay ang mga sumusunod:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Ang mga parameter ay nahahati sa tatlong grupo:

- `--enable-gc --enable-reference-types --enable-multivalue`: Binubuksan ang suporta sa WasmGC, reference types, at multiple return values.
- `-O4 --converge`: Pinakamataas na antas ng optimization, inuulit hanggang sa hindi na magbago ang laki.
- `--strip-debug --strip-producers --strip-target-features`: Tinatanggal ang debugging information at mga non-runtime metadata section.

May dalawang uri ng pass na hindi maaaring i-enable: Ang `--gto` / `--remove-unused-types` / `--type-merging` ay nangangailangan ng `--closed-world` assumption, na sisira ang mga library module na may host `imports`; ang `--minify-imports` naman ay magbabago sa mga pangalan ng import, na sisira ang mga module at built-in binding convention ng `workerd`.

### Hakbang 6: Routing, testing, at pag-deploy

#### HTTP routing

| Method | Path | Deskripsyon |
| --- | --- | --- |
| `GET` | `/` | Impormasyon tungkol sa runtime, Wasm exports, at suporta sa JSPI |
| `GET` | `/hello?name=World` | Ipinapasa ang string sa MoonBit para buuin ang pagbati, pagkatapos ay ibinabalik
| `GET` | `/analyze?text=Hello%20世界%20👋` | Haba sa UTF-16, bilang ng code points, unang character, unang 3 character, at resulta ng pag-reverse
| `POST` | `/echo` | Ibinabalik ang string mula sa request body (nagbabalik ng `405` kung hindi POST) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | Tinatawag ng MoonBit ang upstream `UPSTREAM.fetch` sa pamamagitan ng JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | Tinatawag ng MoonBit ang `cloudflare:sockets` sa pamamagitan ng JSPI |
| Iba pa | Ibang mga path | Nagbabalik ng `404` `{ error: "not_found" }` |

#### Awtomatikong testing at pag-deploy

Sunud-sunod na isinasagawa ng `./test.js` ang tatlong yugto ng pag-verify: binu-build at tinitiyak na nabawasan ang laki; sinusuri nang static ang 5 export ng `wasm:js-string` at ang mga constant sa `wasm:js/string-constants`; at pinapatakbo ang `workerd` kasama ang lokal na TCP echo service para patakbuhin ang lahat ng HTTP/JSPI/TCP test case sa `lib/cases.js`.

Ang online deployment ay direktang isinasagawa ng `./dist.js` at `lib/cloudflare.js` sa pamamagitan ng pagtawag sa Cloudflare Workers REST API v4, at hindi kailangang i-install ang `wrangler`. Bago mag-deploy, i-export ang `CF_ID` at `CF_TOKEN` sa `~/.config/token/cf.js` (o tukuyin ang path gamit ang `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token na may pahintulot sa pag-edit ng Workers";
```

Pagkatapos patakbuhin ang `./dist.js`, muling iko-compile at i-optimize ng script ang `.wasm`, ia-upload ang `mooncf-upstream` at `mooncf-app` at i-bi-bind ang `UPSTREAM`, i-e-enable ang `workers.dev` subdomain ng pareho, at isasagawa ang `onlineCases` validation sa live na address.

#### Mga karaniwang command

| Command | Paglalarawan |
| --- | --- |
| `bun install` | I-install ang mga dependency (kasama ang `workerd`) |
| `./build.js` | I-build, i-optimize, at i-output ang `.wasm` at ang laki nito sa Brotli |
| `./test.js` | Patakbuhin ang build, static imports, at lokal na integration tests |
| `./dev.js` | Simulan ang lokal na `workerd` (`127.0.0.1:8787`) at ang TCP echo service (`127.0.0.1:19999`) |
| `./dist.js` | I-deploy sa Cloudflare at patakbuhin ang online validation |
| `CF_TEST_TCP=1 ./dist.js` | I-deploy at piliting patakbuhin ang online TCP validation |

## V. Mga susunod na plano

Napatunayan na ng kasalukuyang proyekto ang paraan ng pakikipagtulungan ng `wasm-gc`, JS String Builtins, JSPI, at `cloudflare:sockets`. Ang susunod na plano ay palawakin ang mga kakayahang ito upang maging hiwalay na PostgreSQL at Redis client library:

1. **Byte stream transport layer (`mooncf/socket`)**: Baguhin ang kasalukuyang single text request na maging long-connection binary byte stream (`Bytes` / `Uint8Array`) read/write bridge, na sumusuporta sa `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` upgrade, at timeout handling.
2. **Redis client (`mooncf/redis`)**: Gamitin ang purong MoonBit para i-implement ang RESP2 / RESP3 stream parsing at encoding, na sumusuporta sa `AUTH` / `HELLO`, mga karaniwang KV/Hash/List/ZSet command, Pipeline, at `MULTI` / `EXEC`.
3. **PostgreSQL client (`mooncf/pg`)**: Gamitin ang purong MoonBit para i-implement ang Wire Protocol v3, kasama ang `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 authentication, Simple/Extended Query parameterized queries, transaction, at pag-decode ng mga karaniwang type.

## VI. Mga sanggunian

- [Opisyal na blog ng MoonBit: Paliwanag sa suporta para sa JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Opisyal na dokumentasyon ng MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repository ng panukala para sa WebAssembly GC](https://github.com/WebAssembly/gc)
- [Panukala para sa WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Panukala para sa WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Opisyal na blog ng V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Open-source na repository ng Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentasyon ng Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentasyon ng Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Live na demo address ng mooncf](https://mooncf-app.5kk.workers.dev/)
