# mooncf

Prosiect arferol lleiaf o MoonBit `wasm-gc` ac `workerd` annibynnol. Ar hyn o bryd, mae router HTTP, llythrennau zero-copy JS String Builtins, JSPI anghyddeith `fetch` a chysylltiadau TCP `cloudflare:sockets` wedi llwyddo, gyda maint `.wasm` wedi'i optimeiddio o 4.0 KB (1.8 KB ar ôl cydgyffwrdd Brotli).

Ar y sylfaen hon, cam nesaf y prosiect fydd cynhyrchu llefaint cysylltu PostgreSQL (Protocol Rhwyll v3) a Redis (RESP2 / RESP3) native i ddefnyddio gan MoonBit `wasm-gc`, wedi'u pacsio ar sail `connect()` Cloudflare.

## Un, Cefndir

Mae Cloudflare Workers a'i amser-ranedd agored `workerd` yn gweithredu ar V8 Isolates, gyda rheolaethau llym ar faint pecyn sgript a chosteg cychwyn oer. Yn yr amgylchedd hwn, roedd cyflwyno iaith arall na JavaScript wedi cael ei atal yn bennaf gan dair peth:

- **Maint amser-ranedd**: Mae ieithoedd gyda chynhadlu gwastraff (e.e. Go) fel arfer yn phecynnu'r amser-ranedd a GC gyda'i gilydd i fewn `.wasm`, gan arwain at fanylion o sawl MB; mae Rust yn llai fawr ond mae logig busnes yn gofyn am drin perchedigaeth a glwsg `wasm-bindgen`.
- **Cost codio ac dadgodi llythrennau**: Nid oes math llythrennau native mewn Wasm traddodiadol, felly bob tro bod JS a Wasm yn trosglwyddo llythrennau at ei gilydd, mae'n rhaid gwneud troseddwynt UTF-8 / UTF-16 a chopiwyddiad cof mewn cof llinol.
- **Addasu I/O anghyddeith**: Mae logig ymyl yn dibynnu'n ddifrifol ar `fetch` a chysylltiadau rhwydwaith; nid yw Wasm cyd-derfyn traddodiadol yn gallaethu aros yn uniongyrchol am `Promise` JS, ac mae defnyddio instrumentation Asyncify yn ehangu maint y allbyddiad.

Mae MoonBit a thri phwedd WebAssembly yn datrys y tair math o broblem hyn ar yr un pryd:

- **WasmGC**: Caiff gosodiad objectau a chynhadlu gwastraff eu gwneud yn uniongyrchol gan y peiriant V8 mael, heb ormod phecynnu amser-ranedd i fewn `.wasm`.
- **JS String Builtins**: Drwy `wasm:js-string` a `wasm:js/string-constants`, mae `String` MoonBit yn cyfateb yn uniongyrchol ag eitem llythrennau JS mewn V8, gan gyflawni trosglwyddiad a dychwelyd zero-copy.
- **JSPI (Uniad Rhoes JS)**: Drwy `WebAssembly.Suspending` a `WebAssembly.promising`, mae V8 yn oedi a ailgychwyn stac galw Wasm, gan galluogi MoonBit i alw API anghyddeith y mael gyda sgrifennu cyd-derfyn arferol.

Roedd `workerd` cynnar heb roi opsiynau cyfansymud a oedd yn ofynnol i JS String Builtins wrth lwytho modwl `.wasm` statig, gan arwain at fethu maniffestio modwlau sydd â `wasm:js-string`. Mae fersiwn newydd `workerd` (versiwn wedi'i dilysuno yma `workerd@1.20261216.1` / V8 `16.0.141.12`) wedi ychwanegu baner gydnasurdeb `wasm_esm_integration_builtins`, ac mae'n darparu JSPI mewn naturiol, gan ganiatáu i'r cyfuniad hwn weithredu'n gyflawn yn lleol ac ar-lein.

## Dau, Nod

1. Darparu template prosiect lleiaf o MoonBit `wasm-gc` + `workerd` y gellir ei ddaddasu a'i aildddefnyddio yn uniongyrchol.
2. Dilysu `JS String Builtins` ar ddefnyddio ASCII, Tsieineg a phar dilynyddion Emoji heb gludo.
3. Dilysu pontio `fetch` anghyddeith a chysylltiadau TCP allgynhreifusol `cloudflare:sockets` drwy JSPI.
4. Darparu paramedrau trincio maint `moon-wasm-opt`, profion awtomatig lleol a sgyriadau cyhoeddi Cloudflare API, gan seilio sylfaen ar gyfer pacsio llefaint cysylltu PostgreSQL / Redis ymlaen.

## Tri, Strwythur a Gwynnau Offer

### Perthynas Galw

```mermaid
flowchart TD
    Client["HTTP Client (curl / porwr)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Router HTTP"]
        WasmJS["src/worker/wasm.js — Cuddu JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Galw ffwythiannau allforiedig"| WasmJS
        WasmJS <-->|"String zero-copy (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI oedi/ailgychwyn)"| Upstream
        Wasm -.->|"env.tcp (JSPI oedi/ailgychwyn)"| TcpJS
    end

    TcpJS -->|"connect() TCP allgynhreifusol"| TcpSrv["Gwasanaeth TCP (127.0.0.1:19999 / rhwyd cyhoeddus)"]
```

`index.js` yn gyfrifol am dderbyn ceisiadau a dosbarthu router, `wasm.js` yn gyfrifol am darganfod `.wasm` a phontio gallu anghyddeith drwy JSPI, prynnu a gwyro llythrennau a chyfuno canlyniadau yn gweithredu mewn `_build/mooncf.wasm`.

### Rhestr Cyfeiriadur

**Ffynhonnell MoonBit (`src/`)**

- `src/moon.pkg`: gosodiad phecyn gwreiddiol, datgodi math `foreign_library` a opsiynau cysylltu `wasm-gc`
- `src/app.mbt`: allforio `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` a `moon.pkg`, atgyfnerthu llythrennau a chanlyniad Unicode
- `src/fetch/`: `fetch.mbt` a `moon.pkg`, mewnforio `env.fetch` a dychwelyd crynodeb ymateb
- `src/tcp/`：`tcp.mbt` a `moon.pkg`, mewnforio `env.tcp` a dychwelyd crynodeb o ymateb TCP

**Haen host y Gweithiwr（`src/worker/`）**

- `src/worker/index.js`：pwynt mewnbwn `workerd` a thrafnidiaeth HTTP
- `src/worker/wasm.js`：sefydlu enghraifft wasm, a phacio `fetch` / `tcp` gyda JSPI
- `src/worker/tcp.js`：gweithrediad darllen a ysgrifennu `connect()` ar gyfer `cloudflare:sockets`
- `src/worker/upstream.js`：Gweithiwr uwchlaw â'r oedi `scheduler.wait()`

**Cyfluniadau a sgriptiau（y cyfeiriadur gwreiddiol a `lib/`）**

- `workerd.capnp`：cyfluniad `workerd` lleol annibynnol
- `moon.mod`, `package.json`：rhestrau dibyniaeth ar gyfer modiwlau MoonBit a Bun
- `build.js` / `lib/build.js`：cyfieithu MoonBit, cywasgu gyda `moon-wasm-opt` a chyfrifo maint Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：archwilio mewnforiadau statig a phrofion integreiddio `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：cychwyn `workerd` lleol a gwasanaeth echo TCP
- `dist.js` / `lib/cloudflare.js`：lwytho Gweithiwr drwy API Cloudflare a gwirio ar-lein

### Fersiynau'r gadwyn offer

| Offer | Fersiwn |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Pedair, cam wrth gam

### Cam 1: Cychwyn yn gyntaf

Ar ôl gosod y dibyniaethau, rhedeg `./test.js` i gadarnhau bod MoonBit, Bun a `workerd` lleol i gyd yn gallu cydweithio'n iawn:

```sh
bun install
./test.js
```

Os yw'r profion yn llwyddiannus, bydd y canlyniad fel a ganlyn:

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

Os oes angen gofyn am bob trafaethod yn ddwylo, gellir rhedeg `./dev.js` i gychwyn y gwasanaeth lleol. Bydd y sgript hon yn gwrando ar `127.0.0.1:8787`（HTTP）a `127.0.0.1:19999`（echo TCP）ar yr un pryd:

```sh
./dev.js
```

Yna gellir defnyddio `curl` i wirio'r rhyngwyneb:

```sh
# Cyflwr gweithredu, ffwythiannau allforio a chefnogaeth JSPI
curl http://127.0.0.1:8787/

# Pasiwch baramedr Tsieineaidd a dychwelwch ddilyniant cyfarch
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Dadansoddiad o ddilyniant sy'n cymysgu ASCII, Tsieineaidd ac Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST testun aml-linell ymlaen ac yn ôl
curl -X POST --data-binary 'line1
Helo 👋' http://127.0.0.1:8787/echo

# Gofyn yn anghydol i'r rhyngwyneb uwchlaw gyda JSPI
curl 'http://127.0.0.1:8787/fetch'

# Gofyn i'r gwasanaeth echo TCP ar borth 19999 lleol gyda JSPI a `connect()`
curl 'http://127.0.0.1:8787/tcp'

# Anfon gofyniad HTTP/1.0 gwreiddiol i example.com:80 drwy TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Mae cod y stori hefyd wedi'i ddatblygu i <https://mooncf-app.5kk.workers.dev/>; trwy ddisodli `http://127.0.0.1:8787` yn y gorchmynion uchod â'r cyfeiriad ar-lein, gellir ei gyrchu'n uniongyrchol（gweler cam 4 am gyfyngiadau TCP ar-lein）.

### Cam 2: Dim salwch ar gyfer dilyniannau（JS String Builtins）

Heb JS String Builtins, mae angen i JS a Wasm gyfnewid dilyniannau drwy gof am linell trwy drawsnewid codi a chopïo. Ar ôl galluogi'r nodwedd hon, mae `String` MoonBit yn cyfateb yn uniongyrchol i gyfeiriad dilyniant JS gwreiddiol V8; nid oes angen copïo cof am linell wrth basio ffwythiannau, dychwelyd gwerthoedd na chydio dilyniannau.

Mae ffeil cyfluniad y pecyn gwreiddiol `src/moon.pkg` fel a ganlyn:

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

Mae `foreign_library` yn dynodi bod y pecyn gwreiddiol yn cael ei gyfieithu'n fodiwl llyfrgof y gall y host ei alw. Mae'r is-beicynnau `src/text/moon.pkg`, `src/fetch/moon.pkg` a `src/tcp/moon.pkg` wedi'u datgan fel `pkgtype(kind: "library")`, ac maent wedi'u cyfluniadu â'r un opsiynau cysylltu `wasm-gc`.

Mae `src/app.mbt` yn defnyddio `#export_name(...)` i allforio'r ffwythiant mewnbwn, tra bod `src/text/text.mbt` yn defnyddio dulliau dilyniant safonol yn uniongyrchol:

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

Pan ddelir `"Hello 世界 👋"` i mewn, mae `/analyze` yn dychwelyd `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Mae'r Emoji `👋` yn cymryd 2 uned cod UTF-16, felly mae `length()` yn `11`, tra bod `char_length()`, sy'n cyfrif yn ôl pwyntiau cod Unicode, yn `10`; ni fydd `rev()` hefyd yn torri'r pâr procsid yn anghywir.

Rhaid i'r host agor y nod cydnawsedd yn `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Os yw'r nod hwn ar goll, bydd `workerd` yn ystyried `wasm:js-string` yn fewnforiad arferol ac yn ceisio'i ddod o hyd, gan arwain at fethiant wrth sefydlu'r enghraifft.

Trwy ddefnyddio `lib/wasm.js` i ddadansoddi `_build/mooncf.wasm`, gellir gweld yr holl fewnforiadau statig:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 o gysonion dilyniant global
```

Fodd bynnag, wrth ymweld â `GET /` yn ystod gweithredu `workerd`, dim ond `env` y bydd `WebAssembly.Module.imports()` yn ei ddychwelyd, oherwydd bod yr embedder eisoes wedi darparu'r builtins a'r cysonion dilyniant yn uniongyrchol.

### Cam 3: `fetch` anghydol（JSPI）

Ar hyn o bryd, nid oes gan `moonbitlang/core/async` weithrediad cylch digwyddiadau `wasm-gc`; bydd alw uniongyrchol i `@async.sleep` yn rhoi'r camgymeriad `sleep() is unimplemented on WASM backend`. Mae'r prosiect hwn yn defnyddio JSPI i gysylltu â I/O anghydol: ar ochr MoonBit, cadwir y ffwythiannau'n ddeunyddol, ac tra'n aros, mae V8 yn atal ac yn ailgychwyn y stack galw Wasm.

Yn gyntaf, datgannwch swyddogaeth fewnosod y gweinydd `env.fetch` yn ôl argraff syncron yn `src/fetch/fetch.mbt`:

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

Yn nesaf, paratoi bacio JSPI yn `src/worker/wasm.js`: pacywch fewnosodiadau anghynhyngrhyd gyda `WebAssembly.Suspending`, ac esgorrwch bwynt cymharol anghynhyngrhyd gyda `WebAssembly.promising` fel swyddogaeth sy'n dychwelyd `Promise`:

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

Er mwyn dilysu'r broses o atal ac adfer, mae `src/worker/upstream.js` yn defnyddio `await scheduler.wait(ms)` i adeiladu oedi anghynhyngrhyd go iawn:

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

Pan gaiff cais `/fetch?path=/delay?ms=300&text=...`, mae V8 yn myned i Wasm trwy `fetchSummary`, gan galw `host_fetch` sy'n taro mewnosodiad `Suspending` gan atal y blwch stack presennol; ar ôl i ateb `upstream.js` ddychwelyd, mae V8 yn adfer y blwch stack a pharhau i weithredu `summarize` ac yn y pen draw yn cwrdd y `Promise`.

### Cam 4: TCP Gynhenidol (`cloudflare:sockets`)

Mae TCP allweddol yn aildefnyddio'r un mecanwaith JSPI. Datgannir mewnosodiad `host_tcp` yn `src/tcp/tcp.mbt`, ac yn torri'r 64 cymeriad cyntaf i ddychwelyd crynodeb:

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

Mae `src/worker/tcp.js` yn galw `connect()` Cloudflare Workers i sefydlu cysylltiad ac yn darllen/ysgu data llif, gyda thyllbwr darlleniad sengl o `MAX_BYTES = 65536`, ac mae'n cau'r sôcet mewn `finally`:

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

Mae `src/worker/wasm.js` wedi ychwanegu `try/catch` i `tcpExchange`, ac ar gwymp cysylltiad mae'n dychwelyd `"TCP_ERROR: <goblygiad gwall>"` i MoonBit.

Mae angen caniatáu i `workerd` gael mynediad at gylchgrawn lleol a rhwydwaith er mwyn rhedeg lleol. Mae `workerd.capnp` wedi cyfrifo gwasanaeth `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Mae'r `lib/tcp-server.js` cyfatebol yn gwrando ar `127.0.0.1:19999`, ar gael data yn ysgrifennu yn ôl `"echo:" + payload` ac yn cau'r cysylltiad. Ar `workerd` annibynnol lleol, mae pob prawf `/tcp` yn llwyddo; ar y cyfrif prawf cyfredol ar y gwe, mae `connect()` yn dychwelyd `TCP_ERROR: proxy request failed`, felly mae `./dist.js` yn gorgyffwrdd gwiredd TCP ar-lein yn ddiofyn, gellir gorfod rhedeg gyda `CF_TEST_TCP=1 ./dist.js`.

### Cam 5: Optimeiddio Maint (`moon-wasm-opt`)

Yn `lib/build.js`, ar ôl cyflwyno `release`, mae'n galw `moon-wasm-opt` (Binaryen 125) sydd â chain MoonBit i optimeiddio eilradd:

| Cam | Maint |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (lleihau 2.2 KB, gostyngiad 35.9%) |
| Ar ôl pwysau Brotli | `1.8 KB` |

Dyma'r gorchmynion a ddefnyddir:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Rhennir swyddogaethau'r paramedrau yn dair grŵp:

- `--enable-gc --enable-reference-types --enable-multivalue`: agor cefnogaeth WasmGC, mathau cyfeirio a niferol werthoedd dychwelyd.
- `-O4 --converge`: optimeiddio lefel uchaf ac ailadrodd hyd nes nad oes newid mewn maint.
- `--strip-debug --strip-producers --strip-target-features`: tynnu data diargeddu a rhannau metaddata amgyrru amser.

Mae dau fath o bas nad ydynt yn gallu bod yn agored: `--gto` / `--remove-unused-types` / `--type-merging` sydd angen gofyniad `--closed-world`, bydd yn torri modiwlau llyfrau gyda `imports` gweinydd; `--minify-imports` yn ail-enwi enwau mewnosod, torri cytundebau modiwl a chysylltiadau mewnol `workerd`.

### Cam 6: Rhosio, Prubar a Chhoelio

#### Rhosio HTTP

| Dull | Llwybr | Esboniad |
| --- | --- | --- |
| `GET` | `/` | Gwybodaeth am amser gweithredu, allgofnodiadau wasm a chefnogaeth JSPI |
| `GET` | `/hello?name=World` | String yn mynd i MoonBit i gyfuno croesaw ac yn dychwelyd |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Hyd UTF-16, nifer codpwyntiau, cymeriad cyntaf, 3 cymeriad cyntaf, canlyniad gwrthdroi |
| `POST` | `/echo` | String corff cais yn dychwelyd (dim POST yn dychwelyd `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit yn galw `UPSTREAM.fetch` yn y ffynhonnell trwy JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit yn galw `cloudflare:sockets` trwy JSPI |
| Arall | Llwybrau eraill | Dychwelyd `404` `{ error: "not_found" }` |

#### Prabwedd Gyfathrebu a Chhoelio

Mae `./test.js` yn gwblhau tri cam dilysu: adeiladu ac yn cadw maint lleihau, gwireddo 5 allgofnodiad `wasm:js-string` a chonstanta `wasm:js/string-constants` yn statig, ac yn codi `workerd` a gwasanaeth TCP echo lleol i weithredu pob achos HTTP/JSPI/TCP mewn `lib/cases.js`.

Mae cyflwyno ar-lein yn cael ei gwblhau gan `./dist.js` a `lib/cloudflare.js` drwy galw API REST Cloudflare Workers v4 yn uniongyrchol, heb orfod gosod `wrangler`. Cyn cyflwyno, allforiwch `CF_ID` a `CF_TOKEN` yn `~/.config/token/cf.js` (neu trwy nodi llwybr gyda `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token ag awdurdod golygu ar Workers";
```

Ar ôl gweithredu `./dist.js`, bydd y sgript yn ailgynfyrdlu ac yn optimeiddio `.wasm`, yn uwchlwytho `mooncf-upstream` a `mooncf-app` ac yn eu rhwymhau i `UPSTREAM`, yn chychwyn enwau is-dolen `workers.dev` ar y ddwy, ac yna yn gweithredu dilysiad `onlineCases` ar yr hygyrchedd ar-lein.

#### Gwaith Cyffredin

| Gwaith | Dull |
| --- | --- |
| `bun install` | Gosod y dibyniadau (gan gynnwys `workerd`) |
| `./build.js` | Ailgynfyrdlu, optimeiddio ac alluog maint `.wasm` a Brotli |
| `./test.js` | Gweithredu ailgynfyrdlu, importau statig a phrofiadau integreiddio lleol |
| `./dev.js` | Chychwyn `workerd` lleol (`127.0.0.1:8787`) a gwasanaeth echo TCP (`127.0.0.1:19999`) |
| `./dist.js` | Rhoi ar gael ar Gylchofferyn a gweithredu dilysiad ar-lein |
| `CF_TEST_TCP=1 ./dist.js` | Rhoi ar gael ac gweithredu dilysiad TCP ar-lein yn orfodol |

## Y Pumed, Camau Nesaf

Mae'r prosiect presennol wedi dilysu modd cydweithredu `wasm-gc`, JS String Builtins, JSPI a `cloudflare:sockets`. Mae'r cynllun nesaf yn seiliedig ar hyn i eangu'r gallu hwn i lebrari clieint PostgreSQL a Redis annibynnol:

1. **Haen trawsfer llif bythodau (`mooncf/socket`)**: Trawsnewid y cais testun unwaith presennol i bont darllen a sgrifennu llif bythodau binodeg cysylltiad hir (`Bytes` / `Uint8Array`), gan gefnogi `secureTransport: "off" | "on" | "starttls"`, diweddariad `socket.startTls()` a threfedu amseroedi.
2. **Client Redis (`mooncf/redis`)**: Wedi'i adeiladu mewn MoonBit pur, gan ddarparu darlleniad a chodiad llifo RESP2 / RESP3, yn cefnogi `AUTH` / `HELLO`, gorchymannau KV/Hash/List/ZSet cyffredin, Pipeline a `MULTI` / `EXEC`.
3. **Client PostgreSQL (`mooncf/pg`)**: Wedi'i adeiladu mewn MoonBit pur, gan ddarparu Wire Protocol v3, gan gynnwys `SSLRequest`, `StartupMessage`, dilysuo Cleartext / MD5 / SCRAM-SHA-256, holi parametredig Simple/Extended Query, trafnïau a chodiad mathau cyffredin.

## Chwech, Cyfeiriadau

- [Blog swyddogol MoonBit: Nodiadau Cefnogaeth JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Dogfennaeth swyddogol MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Storfa argymhelliad GC WebAssembly](https://github.com/WebAssembly/gc)
- [Argymhelliad JS String Builtins WebAssembly](https://github.com/WebAssembly/js-string-builtins)
- [Argymhelliad integreiddio JavaScript Promise (JSPI) WebAssembly](https://github.com/WebAssembly/js-promise-integration)
- [Blog swyddogol V8: Cyflwyno API JSPI WebAssembly](https://v8.dev/blog/jspi)
- [Storfa cod agored Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dogfennaeth Cloudflare Workers: Sockets TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dogfennaeth Cloudflare Workers: Banerion Cydnabod](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Cyfeiriad arddangosfa ar-lein mooncf](https://mooncf-app.5kk.workers.dev/)
