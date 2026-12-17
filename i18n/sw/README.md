# mooncf

Mradi mdogo wa amri ya MoonBit `wasm-gc` pamoja na `workerd` huria. Sasa njia za HTTP, stringi isiyo na nakili ya JS String Builtins, `fetch` ya asincia ya JSPI na muungano wa TCP wa `cloudflare:sockets` zimekamilika, ukubwa wa `.wasm` baada ya kuboresha ni 4.0 KB (1.8 KB baada ya mkataba wa Brotli).

Kulingana na msingi huu, hatua ifuatayo ya mradi itafunga mifumo ya muunganiko asilia wa PostgreSQL (Wire Protocol v3) na Redis (RESP2 / RESP3) kwa matumizi ya MoonBit `wasm-gc`, kulingana na Cloudflare `connect()`。

## 1. Mazingira

Cloudflare Workers na mzunguko wake wa chanzo huria `workerd` hufanya kazi kwenye V8 Isolates, ikidhibiti kwa mkali ukubwa wa pakiti ya skripiti na muda wa kuanzisha baridi. Kuingiza lugha ambazo si JavaScript kwenye mazingira kama haya, kabla ilikuwa imeganda kwa mambo matatu:

- **Ukubwa wa mzunguko**: Lugha zenye ushafishaji wa taka (k.m., Go) kwa kawaida huweka mzunguko na GC kwenye `.wasm`, ukubwa mara nyingi unafika takribani MB chache; Rust ni ndogo kwa ukubwa, lakini mantiki ya biashara inahitaji kutengeneza uwindo na ufunuo wa `wasm-bindgen`.
- **Gharama ya kufunga/kufungua stringi**: Wasm ya kawaida haina aya ya stringi asilia; kila wakati JS na Wasm zinapobadilishana stringi, ubadilishaji wa UTF-8 / UTF-16 na nakili ya kumbukumbu huandaliwa kwenye kumbukumbu ya mstari.
- **Mabadiliko ya I/O ya asincia**: Mantiki ya ukingo inategemea sana `fetch` na muunganiko wa mtandao; Wasm ya kawaida ya mstari haiwezi kusubiri `Promise` ya JS moja kwa moja, na kubadili Asyncify instrumentation ingeongeza ukubwa wa toleo.

MoonBit na sifa tatu za WebAssembly zinatatua makundi haya matatu ya matatizo kwa wakati mmoja:

- **WasmGC**: Uwekaji wa vitu na ushafishaji wa taka huachwa moja kwa moja kwa injini ya V8 ya mwenyeji, bila hitaji ya kufunga mzunguko ndani ya `.wasm`.
- **JS String Builtins**: Kupitia `wasm:js-string` na `wasm:js/string-constants`, MoonBit `String` inalinganisha moja kwa moja na vitu vya stringi za JS ndani ya V8, kikokotoa upepelekeaji na ureje wa thamani bila nakili.
- **JSPI（JavaScript Promise Integration）**: Kupitia `WebAssembly.Suspending` na `WebAssembly.promising`, V8 inasimamisha na kurejesha stack ya vitendo vya Wasm, ikiruhusu MoonBit kuita API za asincia za mwenyeji kwa andiko la kawaida la mstari。

Awali `workerd` haikupaswi chaguzi za kuunganisha zinazohitajika na JS String Builtins wakati wa kuleta moduli za `.wasm` zisizo na mabadiliko, ikiwa moduli zenye `wasm:js-string` zilikosa kuunda. Tohoje la `workerd` (tohoje lililothibitishwa hapa `workerd@1.20261216.1` / V8 `16.0.141.12`) limeongeza alama ya uwiano `wasm_esm_integration_builtins` na kutoa JSPI asilia, ikiruhusu mchanganyiko huu kufanya kazi kikamilifu na mtandaoni.

## 2. Malengo

1. Kutoa templeti ya mradi mdogo wa MoonBit `wasm-gc` + `workerd` inayoweza kugawanywa na kutumwa tena mara moja.
2. Kuthibitisha uwiano isiyo na nakili ya `JS String Builtins` kwenye ASCII, Kichina na jozi za surrogati za Emoji.
3. Kuthibitisha kuunganisha asincia `fetch` na muunganiko wa TCP wa nje wa `cloudflare:sockets` kupitia JSPI.
4. Kutoa vigezo vya kukata ukubwa wa `moon-wasm-opt`, majaribio ya kiotomatiki ya ndani na skripti za kutuma za Cloudflare API, ikiweka msingi kwa kufunga baadaye mifumo ya muunganiko wa PostgreSQL / Redis.

## 3. Muundo na Zana

### Uhusiano wa Vitendo

```mermaid
flowchart TD
    Client["HTTP Client (curl / kivinjari)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Njia za HTTP"]
        WasmJS["src/worker/wasm.js — Ufunguo wa JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Kuita kifungu kilichotolewa"| WasmJS
        WasmJS <-->|"String isiyo na nakili (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI kusimamisha/kurejesha)"| Upstream
        Wasm -.->|"env.tcp (JSPI kusimamisha/kurejesha)"| TcpJS
    end

    TcpJS -->|"connect() TCP ya nje"| TcpSrv["Huduma ya TCP (127.0.0.1:19999 / mtandao wa umma)"]
```

`index.js` inajibu kupokea ombi na kutoa njia za trafiki, `wasm.js` inajibu kuunda `.wasm` na kuunganisha uwezo wa asincia kupitia JSPI, usindikaji wa stringi na kukusanya matokeo huendeshwa kwenye `_build/mooncf.wasm`.

### Orodha ya Sakafu

**Chanzo cha MoonBit (`src/`)**

- `src/moon.pkg`: Mpangilio wa mfumo kuu, unainua aina ya `foreign_library` na chaguzi za kuunganisha `wasm-gc`
- `src/app.mbt`: Inatoa `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` na `moon.pkg`, muunganisho wa stringi na uchambuzi wa Unicode
- `src/fetch/`: `fetch.mbt` na `moon.pkg`, kuingiza `env.fetch` na kurudisha muhtasari wa jibu
- `src/tcp/`: `tcp.mbt` na `moon.pkg`, inaweza kuingiza `env.tcp` na kurudisha muhtasari wa jibu la TCP

**Tabaka ya mwenyeji wa Worker (`src/worker/`)**

- `src/worker/index.js`: kilele cha `workerd` na njia za HTTP
- `src/worker/wasm.js`: kuunda wasm, na kupanga `fetch` / `tcp` kwa JSPI
- `src/worker/tcp.js`: utejaaji wa kuandika na kusoma wa `connect()` ya `cloudflare:sockets`
- `src/worker/upstream.js`: Worker ya mwanachumi yenye uchelewushi wa `scheduler.wait()`

**Muundo na skripti (kibao cha msingi na `lib/`)**

- `workerd.capnp`: muundo huria wa `workerd` ya ndani
- `moon.mod`, `package.json`: orodha ya moduli za MoonBit na makini ya Bun
- `build.js` / `lib/build.js`: kutungandisha MoonBit, mwinuko wa `moon-wasm-opt` na takwimu za ukubwa wa Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: uchujaji wa imports za kimwagofu na kipimo cha ushirikiano wa `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: kuanzisha `workerd` ya ndani na huduma ya TCP echo
- `dist.js` / `lib/cloudflare.js`: kupakia Worker kupitia Cloudflare API na kukagusha mtandaoni

### Toleo la mnyororo wa zana

| Zana | Toleo |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Nne, hatua kwa hatua kwa miguu

### Hatua ya 1: Anza kuitumia kwanza

Baada ya kuweka makini, tuma `./test.js` na uhakiki kwamba MoonBit, Bun na `workerd` kwenye kiume chako zinafanya kazi pamoja vizuri:

```sh
bun install
./test.js
```

Baada ya kipimo kupita, matokeo yatakuwa:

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

Ikiwa unahitaji kutaka njia mbalimbali kwa miguu, tuma `./dev.js` kuanzisha huduma ya ndani. Skripti hii itasikiliza `127.0.0.1:8787` (HTTP) na `127.0.0.1:19999` (TCP echo) kwa wakati mmoja:

```sh
./dev.js
```

Kisha unaweza kutumia `curl` kuthibitisha huduma:

```sh
# Hali ya wakati wa kuteleza, kazi za nje na msaada wa JSPI
curl http://127.0.0.1:8787/

# Tuma parameters ya Kichina, rudi mfululizo wa salama
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Uchambuzi wa mfululizo unaounganisha ASCII, Kichina na Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Mzunguko wa maandishi ya mistari mingi ya POST
curl -X POST --data-binary 'line1
Habari 👋' http://127.0.0.1:8787/echo

# Ombi la kasi-kasi la huduma ya mwanachumi kupitia JSPI
curl 'http://127.0.0.1:8787/fetch'

# Ombi la huduma ya TCP echo ya ndani ya eneo la 19999 kupitia JSPI na connect()
curl 'http://127.0.0.1:8787/tcp'

# Tuma ombi la HTTP/1.0 la msingi kwa example.com:80 kupitia TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Maudhui ya repoo pia yamewekwa <https://mooncf-app.5kk.workers.dev/>, badilisha `http://127.0.0.1:8787` katika amri za juu na anwani ya mtandaoni ili uingie moja kwa moja (kikwazuo cha TCP ya mtandaoni tazama hatua ya 4).

### Hatua ya 2: Nakili sifuri ya mfululizo (JS String Builtins)

Bila JS String Builtins, kubadilishana mfululizo kati ya JS na Wasm linahitaji ubadilishaji wa msandiki na nakili kupitia kumbukumbu ya mistari. Ukiwasilisha huu uwezo, `String` ya MoonBit inalingana moja kwa moja na mahusiano ya mfululizo asilia wa JS ya V8, kutoa parameters za kazi, kurudisha na kuunganisha mfululizo hakutumia tena nakili ya kumbukumbu ya mistari.

Faili ya muundo ya paketi ya msingi `src/moon.pkg` ni hivi:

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

`foreign_library` inamaanisha kwamba paketi ya msingi inakusanywa kama moduli ya maktaba kwamba mwenyeji aite. Sub-paketi `src/text/moon.pkg`, `src/fetch/moon.pkg` na `src/tcp/moon.pkg` zimekaririwa kama `pkgtype(kind: "library")`, na zimekamilishwa chaguo za kupakia za `wasm-gc` sawa.

`src/app.mbt` hutumia `#export_name(...)` kutoa kazi ya kuingia, `src/text/text.mbt` hutumia moja kwa moja mbinu za kawaida za mfululizo:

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

Ukitoa `"Hello 世界 👋"`, `/analyze` hurudisha `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` hunata 2 ya vitu vya msimbo wa UTF-16, kwa hivyo `length()` ni `11`, `char_length()` inayohesabu kwa vipeo vya Unicode ni `10`, na `rev()` haitachemsha jozi ya suruga.

Upande wa mwenyeji lazima ufungule alama ya ushirikiano katika `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ikiwa alama hio haipo, `workerd` itachukulia `wasm:js-string` kama import ya kawaida, na kusababisha kushindwa kwa uundaji.

Kutumia `lib/wasm.js` kuchambua `_build/mooncf.wasm` unaweza kuona imports zote za kimwagofu:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: konstanti 18 za mfululizo global
```

Hapo `workerd` wakati wa kuteleza kuingia `GET /`, `WebAssembly.Module.imports()` itarudisha `env` pekee, kwa sababu builtins na konstanti za mfululizo tayari zimetolewa na embedder.

### Hatua ya 3: `fetch` ya kasi-kasi (JSPI)

`moonbitlang/core/async` sasa haina utejaaji wa mzunguko wa tukio wa `wasm-gc`, kukita `@async.sleep` moja kwa moja kutaonyesha `sleep() is unimplemented on WASM backend`. Mradi huu unatumia JSPI kuungana na I/O ya kasi-kasi: upande wa MoonBit unabaki na andishi za kazi za wakati-mmoja, wakati wa kusubiri V8 inasimamisha na kurejesha stack ya ukitaji wa Wasm.

Kwanza, katika `src/fetch/fetch.mbt`, taanga kazi ya uingizaji wa hosti `env.fetch` kwa ishara ya mkondo:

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

Kisha katika `src/worker/wasm.js`, fanyia uzio wa JSPI pande zote mbili: uingizaji usio wa mkondo tuzaliwe kwa `WebAssembly.Suspending`, eneo la kuingia lisilo la mkondo liundishwe kwa `WebAssembly.promising` kama kazi inayorudisha `Promise`:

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

Ili kuhakiki mchakato wa ushikivu na urejeshaji, `src/worker/upstream.js` hutumia `await scheduler.wait(ms)` kujenga ucheleweshaji wa kweli usio wa mkondo:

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

Lipokuwa na ombi la `/fetch?path=/delay?ms=300&text=...`, V8 huingia kwenye Wasm kupitia `fetchSummary`, huiita `host_fetch` ikiwa imegusa uingizaji wa `Suspending` inashika fremu ya sasa ya stack; mpiko wa `upstream.js` ukirudishwa, V8 inarejesha fremu ya stack inaendelea kutumia `summarize` na hatimaye kuridhisha `Promise`.

### Hatua ya 4: TCP ya asili (`cloudflare:sockets`)

TCP ya kutoka inatumia mifumo ileile ya JSPI. `src/tcp/tcp.mbt` inataanga uingizaji wa `host_tcp`, na ikichota herufu 64 za kwanza ikirudisha muhtasari:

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

`src/worker/tcp.js` inaita `connect()` ya Cloudflare Workers kujenga muunganisho na kusoma na kuandika data ya mtiririko, ukomo wa kusoma mara moja ni `MAX_BYTES = 65536`, mwishoni kufunga socket ndani ya `finally`:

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

`src/worker/wasm.js` imeongeza `try/catch` kwa `tcpExchange`, ikiwa hitilafu ya muunganisho inakutoka inamrudisha MoonBit `"TCP_ERROR: <habari ya hitilafu>"`.

Uendeshaji wa ndani unahitaji kuruhusu `workerd` kufikia loop ya ndani na mtandao. `workerd.capnp` imeandaa huduma ya `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Kifichu kinacholingana, `lib/tcp-server.js`, kinasikiliza `127.0.0.1:19999`, ikipokea data inayomrudisha `"echo:" + payload` na kufunga muunganisho. Chini ya `workerd` ya ndani ya kujitegemea, majaribio ya `/tcp` yote yamefanikiwa; akaunti ya majaribio ya sasa inapofanya `connect()` mtandaoni Cloudflare inarudisha `TCP_ERROR: proxy request failed`, kwa hiyo `./dist.js` kwa chaguo-msingi hupitia uhaliaji wa TCP ya mtandaoni, inaweza kufadhiliwa kupitia `CF_TEST_TCP=1 ./dist.js`.

### Hatua ya 5: Uteuzi wa ukubwa (`moon-wasm-opt`)

`lib/build.js` baada ya kusanifisha `release`, inaita `moon-wasm-opt` (Binaryen 125) iliyoandikwa mfululuo wa zana za MoonBit kufanya uteuzi wa pili:

| Awamu | Ukubwa |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (imepungua 2.2 KB, kiwango cha kupungua 35.9%) |
| Baada ya kukandakiza kwa Brotli | `1.8 KB` |

Amri inayotumika ni kama ifuatavyo:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Vipengele vinagawanywa kundi tatu:

- `--enable-gc --enable-reference-types --enable-multivalue`: inawezesha WasmGC, aina za rejea na msaada wa thamani nyingi za kurudishwa.
- `-O4 --converge`: uteuzi wa kiwango cha juu zaidi na kutorudisha hadi ukubwa usitobadiliki.
- `--strip-debug --strip-producers --strip-target-features`: hutoa habari za ugawanishaji na sehemu za metadata za kutokuwa wakati wa utumizi.

Nyenjazo mbili zisizoweza kuashwa: `--gto` / `--remove-unused-types` / `--type-merging` zinahitaji dhana ya `--closed-world`, zitaharibu moduli za kitabati zenye `imports` za hosti; `--minify-imports` huiandikisha upya majina ya uingizaji, inaharibu mkataba wa moduli na uashiriaji wa ndani wa `workerd`.

### Hatua ya 6: Urambazaji, Majaribio na Kutolewa

#### Urambazaji wa HTTP

| Mbinu | Njia | Maelezo |
| --- | --- | --- |
| `GET` | `/` | Habari za mzunguko wa utumizi, exports za wasm na msaada wa JSPI |
| `GET` | `/hello?name=World` | Neno la herufu linatolewa kwenye MoonBit, linachanganya salamu kisha linarudishwa |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Ukubwa wa UTF-16, idadi ya kodi, herufu ya kwanza, herufu 3 za kwanza, matokeo ya kugeuzia |
| `POST` | `/echo` | Neno la herufu la mwili wa ombi linarudishwa (isipokuwa POST inarudisha `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit inaita `UPSTREAM.fetch` kupitia JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit inaita `cloudflare:sockets` kupitia JSPI |
| Nyingine | Njia nyingine | Inarudisha `404` `{ error: "not_found" }` |

#### Majaribio ya Kiotomatiki na Kutolewa

`./test.js` hufuzuza hakiki tatu kwa mpangilio: kujenga na kuthibiti kupunguzwa kwa ukubwa, ukaguzi uliostahimili wa exports 5 za `wasm:js-string` na kanuni za `wasm:js/string-constants`, kutunga `workerd` na huduma ya TCP echo ya ndani kufuta kesi zote za HTTP/JSPI/TCP zilizoko `lib/cases.js`.

Uwekaji wa mtandaoni hufanywa kwa `./dist.js` na `lib/cloudflare.js` kutaja Cloudflare Workers REST API v4 moja kwa moja, haishauri kuweka `wrangler`. Kabla ya uwekaji, toa `CF_ID` na `CF_TOKEN` kwenye `~/.config/token/cf.js` (au kupitia `CF_CONFIG` kuonyesha njia):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token yenye ruhusa za kuhariri Workers";
```

Baada ya kutekeleza `./dist.js`, script itakompila upya na kuboisha `.wasm`, kutuma `mooncf-upstream` na `mooncf-app` na kuunganisha `UPSTREAM`, kufungua subdomain ya `workers.dev` kwa zote mbili, kisha kufanya uchunguzi wa `onlineCases` kwa anwani ya mtandaoni.

#### Amri za kawaida

| Amri | Maelezo |
| --- | --- |
| `bun install` | Sakisha vifaa vilivyotegemea (ikiwa `workerd`) |
| `./build.js` | Jenga, boisha na kutoa `.wasm` na ukubwa wa Brotli |
| `./test.js` | Teganisha jenga, imports za kimuundo na majaribio ya ushirikiano wa ndani |
| `./dev.js` | Anzisha `workerd` ya ndani (`127.0.0.1:8787`) na huduma ya TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Tumia kwenye Cloudflare na teganisha uthibitisho wa mtandaoni |
| `CF_TEST_TCP=1 ./dist.js` | Tumia kwenye Cloudflare na kufanya uchunguzi wa TCP wa mtandaoni kwa pamoja |

## Tano, Mpango wa hatua zikuo

Uundaji huu umethibitisha ushirikiano wa `wasm-gc`, JS String Builtins, JSPI na `cloudflare:sockets`; mikakati ya baadaye ni kupanua uwezo huu kuwa maktaba ya wateja wa PostgreSQL na Redis ambayo yanajitegemea:

1. **Tabaka la usafirishaji wa mtiririko wa bati (`mooncf/socket`)**: Kubadilisha ombi la maandishi la mara moja iliwa mwingiliano wa kudumu wa kusoma na kuandika mtiririko wa bati za binari (`Bytes` / `Uint8Array`), kukiunga mkono `secureTransport: "off" | "on" | "starttls"`, kupandisha kwa `socket.startTls()` na usindikaji wa muda wa kupanda.
2. **Mteja wa Redis (`mooncf/redis`)**: Kutekeleza uchambuzi na usakishi wa mtiririko wa RESP2 / RESP3 kwa MoonBit tulie, kukiunga mkono `AUTH` / `HELLO`, amri za kawaida za KV/Hash/List/ZSet, Pipeline na `MULTI` / `EXEC`.
3. **Mteja wa PostgreSQL (`mooncf/pg`)**: Kutekeleza Wire Protocol v3 kwa MoonBit tulie, ikiwa ni pamoja na `SSLRequest`, `StartupMessage`, uthibitisho wa Cleartext / MD5 / SCRAM-SHA-256, uhoofu wa vigezo za Query rahisi/Mpanuzi, miamala na ufungua wa aina za kawaida.

## Sita, Marejeo

- [Blog rasmi ya MoonBit: Maelezo ya msaada wa JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Nyaraka rasmi za MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Hifadhi ya rufaa ya WebAssembly GC](https://github.com/WebAssembly/gc)
- [Rufaa ya WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Rufaa ya Mwingiliano wa JavaScript Promise wa WebAssembly (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog rasmi ya V8: Kujumuisha API ya WebAssembly JSPI](https://v8.dev/blog/jspi)
- [Hifadhi ya chanzo huria ya Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Nyaraka za Cloudflare Workers: Sockets za TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Nyaraka za Cloudflare Workers: Ala za Ulinganisho](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Anwani ya onyesho la mtandaoni la mooncf](https://mooncf-app.5kk.workers.dev/)
