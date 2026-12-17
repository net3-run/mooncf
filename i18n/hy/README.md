# mooncf

MoonBit `wasm-gc`-ի անկախ `workerd`-ի փոքրագույն գործնական նախագիծ։ Մինչ օրս իրականացվել են HTTP ռուտինգ, JS String Builtins-ի զրոյական պատճենման լանցումներ, JSPI-ի ասինխրոն `fetch` և `cloudflare:sockets` TCP կապեր, օպտիմալացված `.wasm`-ի չափը 4.0 KB է (Brotli սեղմումից հետո՝ 1.8 KB)։

Այս հիմքի վրա նախագծի հաջորդ քայլը Cloudflare-ի `connect()`-ի հիման վրա MoonBit `wasm-gc`-ի համար PostgreSQL-ի (Wire Protocol v3) և Redis-ի (RESP2 / RESP3) բնօրինակ կապի գրադարանների փաթեթավորումն է։

## Ա. Կոնտեքստ

Cloudflare Workers-ը և նրա բաց կոդի իմպլեմենտացիա `workerd`-ը V8 Isolates-ի վրա են կատարվում և ստրիկտ սահմանափակումներ ունեն սկրիպտի փաթեթի չափի և սառը գրավման ժամանակի համար։ Այսպիսի միջավայրում ոչ JavaScript լեզու տեղավորելը մինչ օրս հիմնականում խոչընդոտվել է երեք կետերում.

- **Ռաունթեյմի չափ**։ ԳԱՀ ունեցող լեզուները (օրինակ, Go-ը) սովորաբար իրենց ռաունթեյմը և ԳԱՀ-ն միասին են դնում `.wasm`-ում, չափը հաճախ հասնում է քանի MB-ի, Rust-ի չափն փոքր է, բայց բիզնես իմպլեմենտացիայում անհրաժեշտ է մշակել ապահովության իրավունքը և `wasm-bindgen` թմբուկի կոդը։
- **Լանցման կոդավորման/դեկոդավորման ծախսեր**։ Դասական Wasm-ում բնօրինակ լանցման տիպ չկա, ամեն անգամ, երբ JS և Wasm փոխանցում են լանցումներ, անհրաժեշտ է կատարել UTF-8 / UTF-16 փոխակերպում և հիշողության պատճենում չափային հիշողության մեջ։
- **Ասինխրոն I/O հարմարեցում**։ Եզրային իմպլեմենտացիաները շատ են կախված `fetch`-ից և նեթվորկինգ կապերից, դասական սինխրոն Wasm-ը չի կարող անմիջապես սպասել JS `Promise`-ին, իսկ Asyncify ինստրումենտացիայի փոխարինումը կրկին կավելացնի արտադրանքի չափը։

MoonBit-ը և երեք WebAssembly հատկանիշները միաժամանակ լուծում են այս երեք տեսակի խնդիրները.

- **WasmGC**։ Օբյեկտների դասավորությունը և ԳԱՀ-ն ուղղակիորեն վերապահվում են տեր V8 ինժեներին, ռաունթեյմը `.wasm`-ում թմբուկավորելու անհրաժեշտություն չկա։
- **JS String Builtins**։ `wasm:js-string`-ի և `wasm:js/string-constants`-ի միջոցով MoonBit `String`-ը ուղղակիորեն համապատասխանում է V8-ի մեջ JS-ի լանցման օբյեկտին, իրականացնելով զրոյական պատճենման փոխանցումներ և վերադարձներ։
- **JSPI (JavaScript Promise Integration)**։ `WebAssembly.Suspending`-ի և `WebAssembly.promising`-ի միջոցով V8-ը կասեցնում և վերականգնում է Wasm-ի կանչի ստուգը, ինչը MoonBit-ին հնարավորություն է տալիս սովորական սինխրոն գրությամբ կանչել տեր ասինխրոն API-ները։

Վաղ շրջանի `workerd`-ը, բեռնելով ստատիկ `.wasm` մոդուլներ, չէր փոխանցում JS String Builtins-ի համար անհրաժեշտ ավելացնիչ տարբերակներ, ինչի արդյունքում `wasm:js-string` պարունակող մոդուլների ինստանցավորումը անհաջող էր։ Նոր `workerd`-ը (այս հոդվածում ստուգված `workerd@1.20261216.1` / V8 `16.0.141.12`) նորավորված `wasm_esm_integration_builtins` համատեղելիության դրոշ է, միաժամանակ բնօրինակ կերպով ապահովում է JSPI, ինչը այս համադրությանը հնարավորություն է տալիս ամբողջությամբ աշխատել տեղում և օնլայն։

## Բ. Նպատակներ

1. Փաթեթավորել MoonBit `wasm-gc` + `workerd` փոքրագույն նախագծի ուղղակի բաժանելի և ռեուսինգի համար հարմար գործիք։
2. Ստուգել `JS String Builtins`-ի զրոյական պատճենման փոխադարձ համատեղելիությունը ASCII, չինարեն և Emoji պրոկսի զույգերի համար։
3. Ստուգել JSPI-ի միջոցով ասինխրոն `fetch` և `cloudflare:sockets` ելքային TCP կապերի պտուտակավորում։
4. Տալ `moon-wasm-opt`-ի չափի կրճատման տարբերակներ, տեղային ավտոմատացված փորձարկումներ և Cloudflare API-ի հրապարակման սկրիպտեր, ինչը հիմք կստեղծի ապագա PostgreSQL / Redis կապի գրադարանների փաթեթավորման համար։

## Գ. Կառուցվածք և գործիքային շղթա

### Կանչի կապեր

```mermaid
flowchart TD
    Client["HTTP Client (curl / դիտարկիչ)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP ռուտինգ"]
        WasmJS["src/worker/wasm.js — JSPI թմբուկավորում (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Սպասարկման Դարձվածք"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Արտահերթական ֆունկցիաների կանչ"| WasmJS
        WasmJS <-->|"Զրոյական պատճենման String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI կասեցում/վերականգնում)"| Upstream
        Wasm -.->|"env.tcp (JSPI կասեցում/վերականգնում)"| TcpJS
    end

    TcpJS -->|"connect() ելքային TCP"| TcpSrv["TCP սպասարկություն (127.0.0.1:19999 / հանրային ցանց)"]
```

`index.js`-ը պատասխանատու է խնդրանքների ընդունման և ռուտինգի բաշխման համար, `wasm.js`-ը պատասխանատու է `.wasm`-ի ինստանցավորման և JSPI-ի միջոցով ասինխրոն հնարավորությունների պտուտակավորման համար, իսկ լանցումների մշակումը և արդյունքների շարձումը կատարվում են `_build/mooncf.wasm`-ում։

### Ֆայլերի ցանկ

**MoonBit բնօրինակ կոդ (`src/`)**

- `src/moon.pkg`՝ արմատային փաթեթի թմբուկավորում, `foreign_library` տիպի և `wasm-gc` թմբուկավորման տարբերակների հայտարարում
- `src/app.mbt`՝ `hello` / `analyze` / `fetch_summary` / `tcp_exchange` արտահերթական ֆունկցիաներ
- `src/text/`՝ `text.mbt` և `moon.pkg`, լանցումների միացում և Unicode վերլուծություն
- `src/fetch/`՝ `fetch.mbt` և `moon.pkg`, `env.fetch` ներմուծում և պատասխանի ամփոփ տարածքի վերադարձ
- `src/tcp/`՝ `tcp.mbt`-ը և `moon.pkg`-ն, իմպորտում են `env.tcp`-ը և վերադարձնում են TCP պատասխանի ամփոփ արգասարար

**Worker-ի հյուրընկալիչ մակարդակը (`src/worker/`)**

- `src/worker/index.js`՝ `workerd`-ի մուտքային կետը և HTTP ուղղորդումները
- `src/worker/wasm.js`՝ wasm-ի օրինակացումը և JSPI-ով `fetch` / `tcp`-ի շղթանալիք
- `src/worker/tcp.js`՝ `cloudflare:sockets`-ի `connect()` կարդալ/գրել իրականացումը
- `src/worker/upstream.js`՝ `scheduler.wait()` ուշացմամբ հարևիրական Worker

**Կարգավորումներ և սեկրիպտներ (արմատային հանգույց և `lib/`)**

- `workerd.capnp`՝ տեղական անկախ `workerd` կարգավորում
- `moon.mod`-ը, `package.json`-ը՝ MoonBit մոդուլ և Bun կախվածությունների ցուցակ
- `build.js` / `lib/build.js`՝ MoonBit-ի կոմպիլացիա, `moon-wasm-opt` սեղմում և Brotli ծավալի վիճակագրություն
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`՝ statik import-ների ստուգում և `workerd` ինտեգրացիոն թեստեր
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`՝ տեղական `workerd` և TCP echo ծառայության զնդացում
- `dist.js` / `lib/cloudflare.js`՝ Cloudflare API-ով Worker-ի բարձրացում և օնլայն ստուգում

### Գործիքային շղթայի տարբերակներ

| Գործիք | Տարբերակ |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Թ. 4․ Քայլ առ քայլ՝ ձեռքի աշխատանք

### Քայլ 1․ Նախ գործարկել

Կախվածությունները տեղադրելուց հետո գործարկեք `./test.js`-ը և համոզվեք, որ տեղական MoonBit-ը, Bun-ը և `workerd`-ը բոլորը ճիշտ են համագործակցում․

```sh
bun install
./test.js
```

Ստուգումները անցնելուց հետո ելքը կլինի հետևյալը․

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

Եթե ցանկանում եք Ձեռքով հարցումներ կատարել յուրաքանչյուր ուղիի համար, գործարկեք `./dev.js`-ը՝ տեղական ծառայությունը զնդացնելու համար։ Այս սեկրիպտը միաժամանակ լսում է `127.0.0.1:8787` (HTTP) և `127.0.0.1:19999` (TCP echo)․

```sh
./dev.js
```

Վերջում կարող եք `curl`-ով ստուգել ինտերֆեյսները․

```sh
# Գործընթաց, արտահանված ֆունկցիաներ և JSPI աջակցության վիճակ
curl http://127.0.0.1:8787/

# Կինա լեզվով պարամետր անցկացնել, վերադարձնել բարի գալույսի շղթա
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, կինա և Emoji խառնարար շղթայի վերլուծություն
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST բազմաշարա տեքստի խաչաձայն
curl -X POST --data-binary 'line1
Բարեւ 👋' http://127.0.0.1:8787/echo

# JSPI-ով ասինխրոն հարցում հարևիրական ուշացման ինտերֆեյսի
curl 'http://127.0.0.1:8787/fetch'

# JSPI-ով և connect()-ով տեղական 19999 պորտի TCP echo ծառայության հարցում
curl 'http://127.0.0.1:8787/tcp'

# TCP-ով example.com:80 հասցեին բնօրինակ HTTP/1.0 հարցում ուղարկել
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Կոդի պահոցի բովանդակությունը նաև տեղադրված է <https://mooncf-app.5kk.workers.dev/>-ում։ Վերը նշված հրամաններում `http://127.0.0.1:8787`-ը փոխարինեք օնլայն հասցեին՝ ուղիղ մատչելիության համար (օնլայն TCP-ի սահմանափակումները տեսեք քայլ 4)։

### Քայլ 2․ Շղթաների զրոային պատճենում (JS String Builtins)

JS String Builtins-ի բացակայության դեպքում JS-ը և Wasm-ը շղթաներ փոխանակելու համար պարտադիր են lineար մուծանքով կոդավորում փոփոխել և պատճենել։ Այս հատկությունը միացնելուց հետո MoonBit-ի `String`-ը ուղիղ համապատասխանում է V8-ի բնօրինակ JS շղթայի ցուցիչին, և ֆունկցիաների պարամետրերի անցկացումը, վերադարձը և շղթաների միացումը այլևս չեն պատճենում lineար մուծանքը։

Արմատային փաթեթի կարգավորման ֆայլ `src/moon.pkg`-ն հետևյալն է․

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

`foreign_library`-ը ցույց է տալիս, որ արմատային փաթեթը կոմպիլացվում է որպես հյուրընկալիչի կանչերի համար նախատեսված գրադարարային մոդուլ։ Առանձին փաթեթներ՝ `src/text/moon.pkg`-ը, `src/fetch/moon.pkg`-ը և `src/tcp/moon.pkg`-ն ամրագրված են որպես `pkgtype(kind: "library")` և կարգավորված են նույն `wasm-gc` կոմպիլացիոն ընտրանքներով։

`src/app.mbt`-ն օգտագործում է `#export_name(...)`-ը մուտքային ֆունկցիաները արտահանելու համար, իսկ `src/text/text.mbt`-ն ուղիղ օգտագործում է ստանդարտ շղթայի մեթոդները․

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

`"Hello 世界 👋"` անցկացնելիս `/analyze`-ը վերադարձնում է `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`։ Emoji `👋`-ն զբաղեցնում է 2 UTF-16 կոդային միավոր, ուստի `length()`-ը `11` է, իսկ Unicode կոդային կետերով հաշվվող `char_length()`-ը `10` է, և `rev()`-ը չի կոտրում surrogat զույգերը։

Հյուրընկալիչի կողմից անհրաժեշտ է `workerd.capnp`-ում միացնել համատեղելիության փետուրը․

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Եթե այդ փետուրը բացակայում է, `workerd`-ը `wasm:js-string`-ը կնկատի որպես սովորական import փնտրանի, ինչը հանգեցնում է օրինակացման ձախողման։

`lib/wasm.js`-ով `_build/mooncf.wasm`-ը վերլուծելիս կարող եք տեսնել բոլոր statik import-ները․

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 շղթայական հաստատուն global
```

Այն դեպքում, երբ `workerd`-ի գործընթացի ընթացքում անվերջնում եք `GET /`-ը, `WebAssembly.Module.imports()`-ը վերադարձնում է միայն `env`, քանի որ builtins-ները և շղթայական հաստատունները արդեն ուղիղ ապահովված են embedder-ի կողմից։

### Քայլ 3․ Ասինխրոն `fetch` (JSPI)

`moonbitlang/core/async`-ը ներկայումս չունի `wasm-gc` իրադարձանքային ցիկլի իրականացում, ուստի ուղիղ կանչելով `@async.sleep`-ը կստանաք `sleep() is unimplemented on WASM backend` սխալը։ Այս նախագիծը օգտագործում է JSPI ասինխրոն I/O-ի մատչելիության համար. MoonBit-ի կողմը պահում է սինխրոն ֆունկցիաների ոճ, իսկ ակնկալման ընթացքում V8-ը ընդհատում և վերականգնում է Wasm-ի կանչի շղթան։

Նախ `src/fetch/fetch.mbt`-ում համաժամանակային ստորագրությամբ հայտարարեք հոսթի մուտքի ֆունկցիան՝ `env.fetch`՝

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

Ապա `src/worker/wasm.js`-ում երկու կողմերի համար իրականացրեք JSPI փաթեթավորում՝ ասինխրոն մուտքերը փաթաթված են `WebAssembly.Suspending`-ով, իսկ ասինխրոն մուտքի կետը անհասանելի է `WebAssembly.promising`-ով՝ որպես `Promise` վերադարձնող ֆունկցիա՝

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

Կասեցման ու վերականգնման գործընթացը հաստատելու համար `src/worker/upstream.js`-ը օգտագործում է `await scheduler.wait(ms)`՝ իրական ասինխրոն ուշացում ստեղծելու համար՝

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

`/fetch?path=/delay?ms=300&text=...` հարցման դեպքում V8-ը `fetchSummary`-ի միջոցով մուտք է գործում Wasm-ի մեջ, կանչում է `host_fetch`-ը, որը հանդիպելով `Suspending` մուտքին, կասեցնում է ընթացիկ ստորոցի շարանը; Երբ `upstream.js`-ի պատասխանը վերադառնում է, V8-ը վերականգնում է ստորոցի շարանը, շարունակում է կատարել `summarize`-ը և վերջնականապես իրականացնում է `Promise`-ը:

### Քայլ 4՝ Նատիվ TCP (`cloudflare:sockets`)

Գոտեղնացի TCP-ն վերաօգտագործում է նույն JSPI մեխանիզմը: `src/tcp/tcp.mbt`-ում հայտարարված է `host_tcp` մուտքը, որը կտրում է առաջին 64 նշաններն ու վերադարձնում է լուսաբանություն՝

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

`src/worker/tcp.js`-ը կանչում է Cloudflare Workers-ի `connect()`-ը՝ կապ հաստատելու և ֆլուքի տվյալները կարդալ/գրելու համար; մեկ կարդման սահմանը՝ `MAX_BYTES = 65536`, ավարտին `finally`-ում փակում է socket-ը՝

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

`src/worker/wasm.js`-ում `tcpExchange`-ի համար ավելացված է `try/catch`-ը; կապի արտասովորության դեպքում MoonBit-ին վերադարձնում է `"TCP_ERROR: <սխալի հաղորդագրություն>"`։

Տեղական կատարումը պահանջում է `workerd`-ին թույլատրել մատակարել տեղական loopback և ցանց: `workerd.capnp`-ում կարգավորված է `internet` ծառայությունը՝

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Ձերբառը `lib/tcp-server.js`-ը լսում է `127.0.0.1:19999`-ը, տվյալներ ստանալուց հետո գրում է `"echo:" + payload` և փակում է կապը: Տեղական անկախ `workerd`-ի դեպքում `/tcp` փորձարարությունները բոլորը անցնում են; Ներկայիս փորձարարական հաշվին Cloudflare-ի արտադրական միջավայրում `connect()`-ը վերադարձնում է `TCP_ERROR: proxy request failed`, ուստի `./dist.js`-ը լռելյան շրջանցում է ցանցային TCP վալիդացիան; բուռն կատարելու համար կարելի է օգտագործել `CF_TEST_TCP=1 ./dist.js`-ը:

### Քայլ 5՝ Չափի օպտիմիզացիա (`moon-wasm-opt`)

`lib/build.js`-ը `release` համակարգումից հետո կանչում է MoonBit գործիքակառույցի հետ մեկիտված `moon-wasm-opt`-ը (Binaryen 125)՝ երկրորդային օպտիմիզացիա կատարելու համար՝

| Փուլ | Գումար |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB-ով ավելի փոքր, նվազում՝ 35.9%) |
| Brotli սեղմումից հետո | `1.8 KB` |

Օգտագործվող հրամանները հետևյալն են՝

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Պարամետրերի գործառույթները բաժանված են երեք խմբերի՝

- `--enable-gc --enable-reference-types --enable-multivalue`՝ WasmGC, հղումների տեսակների և բազմարժեք վերադարձի աջակցությունը միացնում է։
- `-O4 --converge`՝ ամենաբարձ մակարդակի ոպտիմիզացիա, գործընթացի կրկնում մինչև ծավալը չփոփոխվի։
- `--strip-debug --strip-producers --strip-target-features`՝ դեբագինգի տվյալների և ոչ-առաջխաղացման մետաթվյալների բաժինների հեռացում։

Երկու խմբի pass չի հնարվել ակտիվացնել՝ `--gto` / `--remove-unused-types` / `--type-merging` պահանջում են `--closed-world` ենթադրություն, ինչը կքանդի հոստի `imports` ունեցող մոդուլները, իսկ `--minify-imports`-ը կփոփոխի իմպորտների անունները՝ քանդելով `workerd`-ի մոդուլների և ներքին կապերի պայմանավորվածությունները։

### 6-րդ քայլ՝ Մարշրուտացում, քննություն և թողարկում

#### HTTP Մարշրուտացում

| Մեթոդ | Ճանապարհ | Նշում |
| --- | --- | --- |
| `GET` | `/` | Առաջխաղացման, wasm exports և JSPI աջակցության տեղեկատվություն |
| `GET` | `/hello?name=World` | Շղարշը փոխանցվում է MoonBit-ին, ձևավորվում է ողջույն և վերադարձվում |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 երկարություն, code point-երի քանակ, առաջին նշան, առաջին 3 նշան, հակադարձ արդյունք |
| `POST` | `/echo` | Պահանջման մարմնի շղարշի երկատոմ փոխանցում (ոչ POST-ի դեպքում վերադարձվում է `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit-ը JSPI-ի միջոցով կանչում է վերին հոսքի `UPSTREAM.fetch`-ը |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit-ը JSPI-ի միջոցով կանչում է `cloudflare:sockets`-ը |
| Այլ | Այլ ճանապարհ | Վերադարձվում է `404` `{ error: "not_found" }` |

#### Ավտոմատացված քննություն և թողարկում

`./test.js`-ը հաջորդաբար կատարում է երեք քայլի վերահաստատում՝ կառուցում և ծավալի փոքրացման ստուգում, `wasm:js-string`-ի 5 էքսպորտի և `wasm:js/string-constants`-ի հաստատունների ստատիկ ստուգում, `workerd`-ի և տեղական TCP echo ծառայության բարձրացում՝ `lib/cases.js`-ում բոլոր HTTP/JSPI/TCP օրինակների կատարում։

Որսական տեղակայումը կատարվում է `./dist.js`-ով և `lib/cloudflare.js`-ով, որոնք ուղղակիորեն կանչում են Cloudflare Workers REST API v4-ը, `wrangler`-ի տեղադրումը չի պահանջվում։ Տեղակայումից առաջ `~/.config/token/cf.js`-ում (կամ `CF_CONFIG`-ով նշված ուղիով) արտահանել `CF_ID`-ը և `CF_TOKEN`-ը՝

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token, որն ունի Workers-ի խմբագրման իրավունքներ";
```

«./dist.js» կատարելիս սկրիպտը կվերակազմաշարվի և կօպտիմալացնի `.wasm`-ը, կուղարկի `mooncf-upstream`-ը և `mooncf-app`-ը՝ կպպանդելով `UPSTREAM`-ը, կակտիվացնի երկուսի `workers.dev` ենթատիրույթները, հետո կատարի `onlineCases` ստուգում ինտերնետ հասցեի նկատմամբ։

#### Հաճախ օգտագործվող հրամաններ

| Հրաման | Նկարագրություն |
| --- | --- |
| `bun install` | Կախվածությունների տեղադրում (ներառյալ `workerd`-ը) |
| `./build.js` | Build, օպտիմալացում և `.wasm` + Brotli չափի դուրս ընծայում |
| `./test.js` | Build, statik import-ների և տեղական integration թեստերի կատարում |
| `./dev.js` | Տեղական `workerd`-ի (`127.0.0.1:8787`) և TCP echo ծառայության (`127.0.0.1:19999`) մշաշարժում |
| `./dist.js` | Cloudflare-ում հրապարակում և օնլայն վավերացում |
| `CF_TEST_TCP=1 ./dist.js` | Հրապարակում և օնլայն TCP ստուգման պարտադիր կատարում |

## 5. Հաջորդ քայլերի պլան

Ընթացիկ նախագիծը հաստատել է `wasm-gc`-ի, JS String Builtins-ի, JSPI-ի և `cloudflare:sockets`-ի փոխազդեցության մեթոդը, իսկ հաջորդ պլանը կլինի այս հնարավորությունները ընդլայնել անկախ PostgreSQL և Redis կլայենթային գրքունքների ձևավորման մեջ՝

1. **Բայթային հոսքի փոխանցման շերտ (`mooncf/socket`)**: Ընթացիկ մեկ անգամի տեքստային խնդիրը վերափոխել երկար կապի բինարային բայթային հոսքի (`Bytes` / `Uint8Array`) ընթերցման և գրաֆման բրիջի, աջակցելով `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` փոխարկում և ժամանականցումների մշակում։
2. **Redis կլայենթ (`mooncf/redis`)**: Մաքուր MoonBit-ով իրականացնել RESP2 / RESP3 հոսքային վերլուծություն և կոդավորում, աջակցելով `AUTH` / `HELLO`, հաճախ օգտագործվող KV/Hash/List/ZSet հրամաններ, Pipeline և `MULTI` / `EXEC`։
3. **PostgreSQL կլայենթ (`mooncf/pg`)**: Մաքուր MoonBit-ով իրականացնել Wire Protocol v3-ը, ներառյալ `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 իսկություն, Simple/Extended Query պարամետրացված հարցումներ, գործընթացներ և տարածված տիպերի դեկոդավորում։

## 6. Ծանոթագրություններ

- [MoonBit պաշտոնական բլոգ. JS String Builtins աջակցության մասին](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit պաշտոնական փաստագրություն](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC առաջարկի հանրապետարան](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins առաջարկ](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) առաջարկ](https://github.com/WebAssembly/js-promise-integration)
- [V8 պաշտոնական բլոգ. WebAssembly JSPI API-ի ներկայացում](https://v8.dev/blog/jspi)
- [Cloudflare workerd բաց աղբյուրի հանրապետարան](https://github.com/cloudflare/workerd)
- [Cloudflare Workers փաստագրություն. TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers փաստագրություն. Համատեղման առանցքներ](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf օնլայն ցուցադրության հասցե](https://mooncf-app.5kk.workers.dev/)
