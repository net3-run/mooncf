# mooncf

Pròiseact practaigeach as lugha airson MoonBit `wasm-gc` agus `workerd` neo-eisimeileach. Aig an àm seo, tha ruitheam HTTP, sreathan gun leth-bhreac le JS String Builtins, `fetch` asioncronach le JSPI, agus ceanglaichean TCP le `cloudflare:sockets` air an cur an gnìomh gu soirbheachail; às dèidh optamachaidh, tha meud an `.wasm` aig 4.0 KB (1.8 KB às dèidh compressadh Brotli).

Air a' bhunait seo, is e an ath cheum a' phròiseict leabharan ceangail tùsail a chur ri MoonBit `wasm-gc` airson PostgreSQL (Wire Protocol v3) agus Redis (RESP2 / RESP3), stèidhichte air `connect()` aig Cloudflare.

## I. Cùl-fhiosrachadh

Tha Cloudflare Workers agus an t-ìre-obrachaidh tùs-fosgailte aige, `workerd`, ag ruith air V8 Isolates, le cuingeachaidhean teann air meud phacaid nan sgriobt agus ùine tòiseachaidh fhuar. Ann an àrainneachd den leithid, bha a bhith a' toirt a-steach cànan nach e JavaScript roimhe air a bhacadh gu h-àraidh le trì cùisean:

- **Meud na h-ìre-obrachaidh**: Mar as trice feumaidh cànanan le gainnead-bhreac (leithid Go) an t-ìre-obrachaidh agus an GC a chur còmhla dhan `.wasm`, agus bidh am meud gu tric a' ruighinn grunn MB; ged a tha meud Rust beag, feumar smachd air seilbh agus an gluing `wasm-bindgen` a làimhseachadh ann am logaig bhunasach.
- **Cosgais còdachadh is de-chòdachadh sreathan**: Chan eil seòrsa sreath tùsail aig Wasm traidiseanta; gach turas a thèid sreath a chur eadar JS agus Wasm, feumar UTF-8 / UTF-16 a thionndadh agus an cuimhne a leth-bhreac anns a' chuimhne mearainn.
- **Freagarrachadh I/O asioncronach**: Tha logaig aig oir an lìonra gu mòr an urra ri `fetch` agus ceanglaichean lìonra; chan urrainn do Wasm traidiseanta sioncronach feitheamh gu dìreach ri `Promise` JS, agus ma chleachdar Asyncify airson sgeadachadh, meudaichidh sin meud a' toraidh.

Tha MoonBit, còmhla ri trì feartan WebAssembly, air na trì seòrsaichean duilgheadas seo fhuasgladh:

- **WasmGC**: Tha rèiteachadh nithean agus gainnead-bhreac air an fhàgail gu tur do innleachd V8 an taighe; chan fheumar an t-ìre-obrachaidh a phacadh dhan `.wasm`.
- **JS String Builtins**: Tro `wasm:js-string` agus `wasm:js/string-constants`, tha `String` MoonBit a' freagairt gu dìreach ri nithean sreath JS ann an V8, a' leigeil le paramadairean agus luachan tilleadh a bhith air an cur gun leth-bhreac.
- **JSPI (JavaScript Promise Integration)**: Tro `WebAssembly.Suspending` agus `WebAssembly.promising`, bidh V8 a' cur stad air agus a' leantainn air adhart le stac-còmhraidh Wasm, agus mar sin faodaidh MoonBit API asioncronach an taighe a ghairm le sgrìobhadh sioncronach àbhaisteach.

Ann an dreach tràth de `workerd`, cha deach na roghainnean co-dhèanaimh a bha riatanach airson JS String Builtins a thoirt seachad nuair a chuireadh e modalan `.wasm` stèidhichte an gnìomh, agus mar sin theip air modalan a bha a' cleachdadh `wasm:js-string` a bhith air an instansachadh. Tha an dreach ùr de `workerd` (an dreach a chaidh a dhearbhadh san artaigil seo: `workerd@1.20261216.1` / V8 `16.0.141.12`) air comharra co-chòrdalachd `wasm_esm_integration_builtins` a chur ris, agus tha JSPI tùsail air a thoirt seachad cuideachd, a' leigeil leis an t-susbaint seo obrachadh gu h-iomlan an dà chuid gu h-ionadail agus air-loidhne.

## II. Amasan

1. Teampall pròiseict as lugha a thoirt seachad airson MoonBit `wasm-gc` + `workerd`, a ghabhas sgoltadh agus ath-chleachdadh gu dìreach.
2. Dearbhadh gum bi `JS String Builtins` comasach air conaltradh gun leth-bhreac tro ASCII, Sìonais agus càraidean Emoji.
3. Dearbhadh gum faodar `fetch` asioncronach agus ceanglaichean TCP a-mach le `cloudflare:sockets` a cheangal tro JSPI.
4. Paramadairean gearraidh meud `moon-wasm-opt`, deuchainnean fèin-obrachail ionadail, agus sgriobt foillseachaidh API Cloudflare a thoirt seachad, gus bunait a chur airson leabharan ceangail PostgreSQL / Redis san àm ri teachd.

## III. Structar agus slabhraidh innealan

### Dàimhean gairm

```mermaid
flowchart TD
    Client["HTTP Client (curl / brabhsair)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — ruitheam HTTP"]
        WasmJS["src/worker/wasm.js — còmhdach JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — ceangal seirbheis UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"gairm an fhunksainn às-mhalairt"| WasmJS
        WasmJS <-->|"String gun leth-bhreac (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI stad/leantainn air adhart)"| Upstream
        Wasm -.->|"env.tcp (JSPI stad/leantainn air adhart)"| TcpJS
    end

    TcpJS -->|"connect() TCP a-mach"| TcpSrv["Seirbheis TCP (127.0.0.1:19999 / eadar-lìon poblach)"]
```

Tha `index.js` os cionn iarrtasan a ghabhail agus ruitheaman a sgaoileadh; tha `wasm.js` os cionn `.wasm` a instansachadh agus JSPI a chleachdadh gus comasan asioncronach a cheangal; ruithidh giullachd sreathan agus cruinneachadh toraidh ann an `_build/mooncf.wasm`.

### Liosta nam pasganan

**Còd-tùs MoonBit (`src/`)**

- `src/moon.pkg`: suidheachadh a' phacaid thùsail, a' dearbhadh seòrsa `foreign_library` agus roghainnean ceangail `wasm-gc`
- `src/app.mbt`: a' às-mhalairt `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` agus `moon.pkg`, airson sreathan a chur ri chèile agus anailis Unicode a dhèanamh
- `src/fetch/`: `fetch.mbt` agus `moon.pkg`, a' toirt a-steach `env.fetch` agus a' tilleadh geàrr-chunntas an fhreagairt
- `src/tcp/`: `tcp.mbt` agus `moon.pkg`, a' aonachadh `env.tcp` agus ag aithisg geàrr-tomhas freagairt TCP

**Sreath-ìosda Worker (`src/worker/`)**

- `src/worker/index.js`: ionad-tùs `workerd` is sligheachd HTTP
- `src/worker/wasm.js`: a' cruthachadh wasm, agus a' còmhdail `fetch` / `tcp` le JSPI
- `src/worker/tcp.js`: a' leughadh/sgrìobhadh `connect()` de `cloudflare:sockets`
- `src/worker/upstream.js`: Worker suas-am le dàil `scheduler.wait()`

**Suidheachadh is sgriobaidean (an t-ùine-mhullaig is `lib/`)**

- `workerd.capnp`: suidheachadh `workerd` neo-eisimeachail ionadail
- `moon.mod`, `package.json`: liosta modull MoonBit is euslaintichean Bun
- `build.js` / `lib/build.js`: co-dhèanamh MoonBit, brùthadh `moon-wasm-opt` is cunntas-meudachd Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: sgrùdadh aonachdan staitigeach is deuchainnean co-cheangailte `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: a' tòiseachadh `workerd` ionadail is seirbheis TCP echo
- `dist.js` / `lib/cloudflare.js`: a' cur an Worker suas tro API Cloudflare agus a' dearbhadh air-loidhne

### Dreachan an innleachd-lìn

| Inneal | Dreach |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4, Ceum air cheum a' dol a-steach

### Ceum 1: A' faighinn a' ruith a' chiad uair

Mu dheidhinn stàladh nan euslaintichean, ruit `./test.js` a' dearbhadh gun do ghnèigh MoonBit, Bun is `workerd` ionadail ag obair còmhla gu dearbh:

```sh
bun install
./test.js
```

Nuair a bhitheas na deuchainnean a' dol seachad, bheir an t-às-luchdachadh:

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

Ma tha feum air iarraidhean làimhe do dh'ionadan eadar-dhealaichte, faodar `./dev.js` a dh'ruith gus seirbheis ionadail a thòiseachadh. Bidh an sgriobh seo a' lorg air `127.0.0.1:8787` (HTTP) is `127.0.0.1:19999` (TCP echo) aig an aon àm:

```sh
./dev.js
```

An uair sin, faodar `curl` a chleachdadh gus na h-eachdraidhean a dhearbhadh:

```sh
# An àm-rèidh, gnìomhan air a bhacadh, is staid taic JSPI
curl http://127.0.0.1:8787/

# A' seachnadh paramadair Chanais, a' tilleadh sreang slàinte
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Mìneachadh sreang a' measgachadh ASCII, Canais is Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST teacsa iomair-lìn air ais
curl -X POST --data-binary 'line1
Halò 👋' http://127.0.0.1:8787/echo

# Ag iarraidh earrann dàil suas-am gu neo-astar tro JSPI
curl 'http://127.0.0.1:8787/fetch'

# Ag iarraidh seirbheis TCP echo ionadail air port 19999 tro JSPI is `connect()`
curl 'http://127.0.0.1:8787/tcp'

# A' cur iarrtas HTTP/1.0 amhaithrichte do example.com:80 tro TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Chaidh codas an aonaid a shuidheachadh cuideachd aig <https://mooncf-app.5kk.workers.dev/>. Cuir an t-àite-loidhne an àite `http://127.0.0.1:8787` anns na h-òrdainn gu h-àrd gus faighinn a-steach gu dìreach (faic Ceum 4 airson crìochan TCP air-loidhne).

### Ceum 2: Sreang gun a bhith a' copadh (JS String Builtins)

Gun JS String Builtins, feumaidh sreang eadar JS is Wasm a dh'fhalbhadh tro chuibheasachd cuimhne sreathach le eadar-theangachadh còd is copachadh. Nuair a bhitheas an t-àbhaist seo air a chur an sàs, tha `String` aig MoonBit a' buntainn gu dìreach ri iomraidh sreang JS tùsail V8, agus chan eil copadh cuimhne sreathach a' tachairt ann a bhith a' seachnadh paramadairean, a' tilleadh, is sreang-chòmhlanachadh.

Is e seo am faile suidhigidh modull mullaig `src/moon.pkg`:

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

Tha `foreign_library` a' ciallachd gu bheil an modull mullaig air a cho-dhèanamh mar mheadhan-leabhar airson an ìosda a chur an dreuchd. Tha na fo-mhoduill `src/text/moon.pkg`, `src/fetch/moon.pkg` is `src/tcp/moon.pkg` air an dearbhadh mar `pkgtype(kind: "library")`, le roghainnean ceangail `wasm-gc` co-ionann.

Tha `src/app.mbt` a' cleachdadh `#export_name(...)` gus gnìomhan ionaid-tùs a bhacadh, agus tha `src/text/text.mbt` a' cleachdadh dòighean sreang stannardach gu dìreach:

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

Nuair a chuirear `"Hello 世界 👋"` a-steach, thilleas `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Bidh an Emoji `👋` a' gabhail 2 aonadan-còd UTF-16, mar sin tha `length()` aig `11`, is `char_length()` a' cunntadh le puingean-còd Unicode aig `10`, is cha bhris `rev()` pòlan-dàileach.

Feumaidh an taobh-ìosda am prìomh-charan cothromachd a chur an sàs ann an `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Nam bi an comhar sam, mhairealas `workerd` `wasm:js-string` mar aonachd àbhaisteach, a' adhbhrachadh fàilligeadh cruthachaidh.

Le `lib/wasm.js` a' mìneachadh `_build/mooncf.wasm`, faodar na h-aonachdan staitigeach gu lèir fhaicinn:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globals seud-cunbhalach
```

Ach nuair a bhitheas a' fosgladh `GET /` san àm-rèidh `workerd`, thilleas `WebAssembly.Module.imports()` dìreach `env` a-mhàin, airson gu bheil na builtins is na sreang-cunbhalachan air an toirt gu dìreach leis an embedder.

### Ceum 3: `fetch` neo-astar (JSPI)

Chan eil `moonbitlang/core/async` a' cumail cearcall-tachartasan `wasm-gc` an-dràsta; ma gheibhear `@async.sleep` gu dìreach, bheir e `sleep() is unimplemented on WASM backend`. Bidh an pròiseact seo a' gabhail JSPI gus I/O neo-astar a ghabhail: tha an taobh MoonBit a' cumail sreabhadh gnìomhan sync, fhad 's a thaghas V8 agus ath-thòisicheas e an stack-gairm Wasm.

An toiseach, foillseach an gnìomh na buidhneachd oidhreachd `env.fetch` le comharra synchroneach ann an `src/fetch/fetch.mbt`:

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

An uair sin, stèidhich na pacaidhean JSPI air gach taobh ann an `src/worker/wasm.js`: clòsaidh nan importas asincroneach le `WebAssembly.Suspending`, agus foillseich na prìomh-thaiceagan asincroneach le `WebAssembly.promising` mar fhuincsean a thilleas `Promise`:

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

Gus an pròiseas suspending is resuming a dearbhadh, bidh `src/worker/upstream.js` a' cleachdadh `await scheduler.wait(ms)` gus dàil asincroneach fìor a chruthachadh:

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

Nuair a dh'fheuchas le `/fetch?path=/delay?ms=300&text=...`, thèid V8 a-steach do Wasm tro `fetchSummary`, cuiridh e `host_fetch` an gnìomh a bhuailas an import `Suspending` agus a chuireas an t-urdan stàc làithreach a-steach; nuair a thilleas freagairt `upstream.js`, thòisicheas V8 an t-urdan stàc a-rìr a-rathaidh gus `summarize` a chrìochnachadh agus `Promise` a dhùileachadh.

### Ceum 4: TCP tùsaid ( `cloudflare:sockets` )

Bidh TCP a-mach a' cur an ìomhaigh JSPI shìorraidh an sàs. Tha `src/tcp/tcp.mbt` a' foillseachadh an import `host_tcp` agus a' toirt air ais geàrr-chàradh nan 64 caractar ciad:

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

Bidh `src/worker/tcp.js` a' gairm `connect()` aig Cloudflare Workers gus ceangal a stèidheadh agus dàta sruth a leughadh/sgrìobhadh, le còrr leughaidh aon `MAX_BYTES = 65536`, agus a' dùnadh a' chonn aig `finally` aig deireadh:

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

Tha `src/worker/wasm.js` a' cuairteachadh `tcpExchange` le `try/catch`; air mearachd ceangail, thilleas e `"TCP_ERROR: <mearachd>"` gu MoonBit.

Feumar do `workerd` cead ruigsinneachd do an t-slòpadh-ghluais ionadail is an lìonra. Tha `workerd.capnp` a' cur an t-seirbheis `internet` an sàs:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Bidh `lib/tcp-server.js` a' cur ris a' chur an sàs a' làimhseachadh `127.0.0.1:19999`, a' sgrìobhadh air ais `"echo:" + payload` nuair a gheibh e dàta, agus a' dùnadh a' cheangail. Fo `workerd` ionadail neoni, bidh gach deuchainn `/tcp` a' dhol troimhe; ann an suidheachadh bheò Cloudflare, bidh `connect()` a' tilleadh `TCP_ERROR: proxy request failed` airson an cunntais deuchainn làithreach, agus mar sin bidh `./dist.js` a' seachnadh dearbhaidh TCP bheò gu àbhaist; faodar a dh'fhor

### Ceum 5: Optamachd meud ( `moon-wasm-opt` )

Bidh `lib/build.js` a' gairm `moon-wasm-opt` (Binaryen 125) a tha ann an sèine-innleachdan MoonBit airson optamachd dhan dara turas às dèidh an co-dhèanamh `release`:

| Òir | Meud |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (lùghdaichte 2.2 KB, 35.9% nas lugha) |
| An dèidh comas Brotli | `1.8 KB` |

Se an àithne a chleachdar gu h-ìosal:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Tha feum nan paramadairean air an roinn ann an trì buidhnean:

- `--enable-gc --enable-reference-types --enable-multivalue`: cuiridh e WasmGC, seòrsan iomraidh, agus taic airson ioma-therad sa bhaile.
- `-O4 --converge`: optamachd as àirde, ag ath-dhèanamh gus am bi am meud seasmhach.
- `--strip-debug --strip-producers --strip-target-features`: toir air falbh fiosrachadh deuchaind agus earrannan meata-dhàta nach eil a' ruith aig ùine a' ruith.

Tha dà sheòrsa pass nach urrainn a bhith air an cur an sàs: tha `--gto` / `--remove-unused-types` / `--type-merging` a' feumachdainn an tuairim `--closed-world`, a bhrisidh moduilan leabhar-lìbhrachaidh le `imports` oidhreachd; bidh `--minify-imports` ainmean nan importas ag atharrachadh, a bhrisidh cumantas moduil is ceangal-tùsaid `workerd`.

### Ceum 6: Ruid, deuchainn is foillseachadh

#### Ruid HTTP

| Modh | Slèì | Mìneachadh |
| --- | --- | --- |
| `GET` | `/` | Fiosrachadh na ruith, foillseachaidhean wasm agus taic JSPI |
| `GET` | `/hello?name=World` | String air a ghairm gu MoonBit gus facladh fhaclair a chruthachadh agus a thilleadh |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Fad UTF-16, àireamh code-points, caractar ciad, 3 caractaran ciad, toradh air ais |
| `POST` | `/echo` | Slàn-thur string bhodhag an iarraidh (tha `405` air a thilleadh airson nach e POST) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | Bidh MoonBit a' gairm `UPSTREAM.fetch` suas-tìr tro JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | Bidh MoonBit a' gairm `cloudflare:sockets` tro JSPI |
| Eile | Slèidhean eile | Thilleas `404` `{ error: "not_found" }` |

#### Deuchainn fèin-obrach is foillseachadh

Bidh `./test.js` a' cur an dàrna ceum dearbhaidh an sàs: togail agus dearbhadh lùghdachaidh meud, sgrùdadh stàtach 5 foillseachaidhean `wasm:js-string` agus cunbhalan `wasm:js/string-constants`, an uair sin `workerd` is seirbheis TCP echo ionadail a thogail gus gach cùis HTTP/JSPI/TCP ann an `lib/cases.js` a chur an gnìomh.

Tha foillseachadh bheò air a dhèanamh le `./dist.js` is `lib/cloudflare.js` a' gairm REST API v4 aig Cloudflare Workers gu dìreach; chan fheum `wrangler` a bhith air a stàladh. An toiseach, foillseach `CF_ID` is `CF_TOKEN` ann an `~/.config/token/cf.js` (no slèidh sònraichte le `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token aig a bheil cead deasachaidh Workers";
```

An dèidh `./dist.js` a ruith, nì an sgriobt `.wasm` ath-thogail agus optamachadh, luchdaichidh e suas `mooncf-upstream` agus `mooncf-app`, ceangailidh e `UPSTREAM` riutha, cuiridh e fo-ainmean-sgìre `workers.dev` an dà chuid an gnìomh, agus an uair sin ruithidh e `onlineCases` gus dearbhadh a dhèanamh air an t-seòladh air-loidhne.

#### Cumhain chumanta

| Cumhain | Mìneachadh |
| --- | --- |
| `bun install` | Stàlaich eisimeileachdan (a' gabhail a-steach `workerd`) |
| `./build.js` | Tog, optamaich agus cuir a-mach `.wasm` agus meud Brotli |
| `./test.js` | Ruith togail, imports statach agus deuchainnean còmhla ionadail |
| `./dev.js` | Tòisich `workerd` ionadail (`127.0.0.1:8787`) agus seirbheis TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Foillsich gu Cloudflare agus ruith dearbhadh air-loidhne |
| `CF_TEST_TCP=1 ./dist.js` | Foillsich agus toir air deuchainn TCP air-loidhne a ruith gu dùrachdach |

## Còig, Planaichean airson an ath cheum

Tha an pròiseact làithreach air dòigh-obrachaidh `wasm-gc`, JS String Builtins, JSPI agus `cloudflare:sockets` a dhearbhadh. San àm ri teachd, tha sinn an dùil na comasan sin a leudachadh gu leabharlannan neach-dèiligidh PostgreSQL agus Redis fa leth:

1. **Stèidh tar-chuir sruth-bhìtean (`mooncf/socket`)**: Atharraich an t-iarrtas teacsa aon-ùine làithreach gu drochaid leughaidh-sgrìobhaidh bhinèireach sruth-bhìtean (`Bytes` / `Uint8Array`) le ceangal fada, a' toirt taic do `secureTransport: "off" | "on" | "starttls"`, ùrachadh `socket.startTls()` agus làimhseachadh ùine-sgaoilte.
2. **Neach-dèiligidh Redis (`mooncf/redis`)**: Cleachd MoonBit glan gus sgrùdadh is còdachadh sruth RESP2 / RESP3 a choileanadh, a' toirt taic do `AUTH` / `HELLO`, cumhain KV/Hash/List/ZSet cumanta, Pipeline agus `MULTI` / `EXEC`.
3. **Neach-dèiligidh PostgreSQL (`mooncf/pg`)**: Cleachd MoonBit glan gus Wire Protocol v3 a choileanadh, a' gabhail a-steach `SSLRequest`, `StartupMessage`, dearbhadh Cleartext / MD5 / SCRAM-SHA-256, ceistean paramadaichte Simple/Extended Query, gnothaichean agus de-chòdachadh seòrsaichean cumanta.

## Sia, Stuthan-iomraidh

- [Blog oifigeil MoonBit: Mìneachadh air taic JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Dòchas oifigeil MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Stòras-molaidh WebAssembly GC](https://github.com/WebAssembly/gc)
- [Moladh WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Moladh WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog oifigeil V8: A' taisbeanadh API WebAssembly JSPI](https://v8.dev/blog/jspi)
- [Stòras tùs-fosgailte Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dòchas Cloudflare Workers: Sòcaidean TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dòchas Cloudflare Workers: Flagaichean Co-chòrdailteachd](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Seòladh taisbeanaidh air-loidhne mooncf](https://mooncf-app.5kk.workers.dev/)
