# mooncf

MoonBit `wasm-gc` અને સ્વતંત્ર `workerd`નું લઘુત્તમ પ્રાયોગિક પ્રોજેક્ટ. હાલમાં HTTP રૂટિંગ, JS String Builtins દ્વારા શૂન્ય-કોપી સ્ટ્રિંગ્સ, JSPI એસિંક્રોનસ `fetch` અને `cloudflare:sockets` TCP કનેક્શન ચાલુ છે; ઑપ્ટિમાઇઝ કર્યા પછી `.wasm`નું કદ 4.0 KB છે (Brotli કમ્પ્રેશન પછી 1.8 KB).

આ બેઝલાઇનના આધારે, પ્રોજેક્ટનું આગામી પગલું Cloudflare `connect()` પર આધારિત MoonBit `wasm-gc` માટે PostgreSQL (Wire Protocol v3) અને Redis (RESP2 / RESP3) નેટિવ કનેક્શન લાઇબ્રેરીઓ એન્કેપ્સુલેટ કરવાનું છે.

## એક, પૃષ્ઠભૂમિ

Cloudflare Workers અને તેનો ઓપન-સોર્સ રનટાઇમ `workerd` V8 Isolates પર ચાલે છે, જે સ્ક્રિપ્ટ પેકેજના કદ અને કોલ્ડ સ્ટાર્ટ સમય પર કડક મર્યાદાઓ મૂકે છે. આવા વાતાવરણમાં ગેર-JavaScript ભાષાઓ વાપરવા અત્યાર સુધી મુખ્યત્વે ત્રણ અડચણો પર અટકેલી હતી:

- **રનટાઇમ કદ**: ગાર્બેજ કલેક્શન ધરાવતી ભાષાઓ (જેમ કે Go) સામાન્ય રીતે રનટાઇમ અને GC એકસાથે `.wasm`માં પેક કરે છે, જેનું કદ ઘણી વાર કેટલાક MB સુધી પહોંચે છે; Rustનું કદ ઓછું હોવા છતાં, બિઝનેસ લોજિકમાં ઓનરશિપ અને `wasm-bindgen` ગ્લૂ સંભાળવું પડે છે.
- **સ્ટ્રિંગ એન્કોડિંગ-ડિકોડિંગ ઓવરહેડ**: પરંપરાગત Wasmમાં નેટિવ સ્ટ્રિંગ પ્રકાર નથી; દરેક વખતે JS અને Wasm વચ્ચે સ્ટ્રિંગ પાસ કરવાની ઘટનામાં લિનિયર મેમરીમાં UTF-8 / UTF-16 રૂપાંતરણ અને મેમરી કોપી કરવી પડે છે.
- **એસિંક્રોનસ I/O અનુકૂલન**:

MoonBit અને ત્રણ WebAssembly ખાસિયતોએ એકસાથે આ ત્રણ પ્રકારના પ્રશ્નો ઉકેલ્યા છે:

- **WasmGC** : ઓબ્જેક્ટ લેઆઉટ અને ગાર્બેજ કલેક્શનનું કાર્ય સીધું હોસ્્ટ V8 ઈન્જિનને સોંપવામાં આવે છે, જેથી `.wasm` માં રનટાઇમ પેક કરવાની જરૂર પડતી નથી.
- **JS String Builtins** : `wasm:js-string` અને `wasm:js/string-constants` દ્વારા, MoonBit `String` ને સીધું V8 માં JS સ્ટ્રિંગ ઓબ્જેક્ટ સાથે જોડવામાં આવે છે, જેથી શૂન્ય-કૉપી પેરામીટર પસંદ કરવા અને પરત કરવા શક્ય બને છે.
- **JSPI (JavaScript Promise Integration)** : `WebAssembly.Suspending` અને `WebAssembly.promising` દ્વારા, V8 Wasm કૉલ સ્ટેકને સસ્પેન્ડ અને રિસ્યુમ કરે છે, જેથી MoonBit સામાન્ય સિન્ક્રનસ રિવાઇટિંગ વાપરીને હોસ્્ટના એસિન્ક્રનસ API કૉલ કરી શકે.

પહેલાંના `workerd` માં સ્ટેટિક `.wasm` મોડ્યુલ લોડ કરતી વખતે JS String Builtins માટે જરૂરી કૉમ્પાઈલ ઓપ્શન પાસ કરવામાં આવતા નહોતા, જેના કારણે `wasm:js-string` ધરાવતા મોડ્યુલનું ઇન્સ્ટેન્સિયાસિયન નિષ્ફળ થતું હતું. નવી `workerd` વર્ઝન (આ લેખમાં ચકાસાયેલ વર્ઝન `workerd@1.20261216.1` / V8 `16.0.141.12`) માં `wasm_esm_integration_builtins` કૉમ્પેટિબિલિટી ફ્લેગ ઉમેરવામાં આવ્યો છે, અને JSPI મૂળ્યોરૂપથી ઉપલબ્ધ છે, જેથી આ સંયોજન લોકલ અને લાઈન બંને સ્થળે સંપૂર્ણપણે ચાલે છે.

## બીજું, લક્ષ્ય

1. મૂળ્યોરૂપે ડિમન્ટલ અને પુનઃવણી કરી શકાતી MoonBit `wasm-gc` + `workerd` ની ન્યૂનતમ પ્રોજેક
2. `JS String Builtins` ની ASCII, ચીની અને Emoji સર્વેજેટ જોડીઓ પર શૂન્ય-કૉપી આપસ-કાર્યક્ષમતાની ચકાસણી.
3. JSPI બ્રિજિંગ દ્વારા એસિંક્રનસ `fetch` અને `cloudflare:sockets` આઉટબાઉન્ડ TCP કનેક્શનની ચકાસણી.
4. `moon-wasm-opt` સાઈઝ ઓપ્ટિમાઈઝેશન પેરામીટર્સ, લોકલ ઓટોમેટેડ ટેસ્ટિંગ અને Cloudflare API પ્રિવ્હાઈંગ સ્ક્રિપ્ટ પ્રદાન કરો, જેથી પછીની PostgreSQL / Redis કનેક્શન લાઇબ્રેરી એન્કેપ્સ્યુલેશન માટે મજબૂત પાયો મૂકાય.

## ત્રીજું, માળખું અને ટૂલચેઇન

### કૉલ સંબંધો

```mermaid
flowchart TD
    Client["HTTP Client (curl / બ્રાઉઝર)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP રાઉટિંગ"]
        WasmJS["src/worker/wasm.js — JSPI વ્મ્પ્લર (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"એક્સપોર્ટેડ ફંક્શન કૉલ"| WasmJS
        WasmJS <-->|"શૂન્ય-કૉપી String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI સ્પેન્ડ/રિઝ્યુમ)"| Upstream
        Wasm -.->|"env.tcp (JSPI સ્પેન્ડ/રિઝ્યુમ)"| TcpJS
    end

    TcpJS -->|"connect() આઉટબાઉન્ડ TCP"| TcpSrv["TCP સર્વિસ (127.0.0.1:19999 / પબ્લિક નેટવર્ક)"]
```

`index.js` રિક્વેસ્ટ પ્રાપ્ત કરવા અને રાઉટ ડિસ્પેચ કરવા માટે જવાબદાર છે, `wasm.js` `.wasm` નું ઇન્સ્ટન્સિએશન કરવા અને JSPI દ્વારા એસિંક્રોનસ ક્ષમતાઓને બ્રિજ કરવા માટે જવાબદાર છે, સ્ટ્રિંગ પ્રોસેસિંગ અને પરિણામ એસેમ્બલી `_build/mooncf.wasm` માં ચલાવાય છે.

### ડિરેક્ટરી યાદી

**MoonBit સોર્સ કોડ (`src/`)**

- `src/moon.pkg`: રૂટ પેકેજ કન્ફિગરેશન, `foreign_library` પ્રકાર અને `wasm-gc` લિંકિંગ વિકલ્પોની જાહેરાત
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` નું એક્સપોર્ટ
- `src/text/`: `text.mbt` અને `moon.pkg`, સ્ટ્રિંગ કન્કેટેનેશન અને Unicode વિશ્લેષણ
- `src/fetch/`: `fetch.mbt` અને `moon.pkg`, `env.fetch` ની આયાત અને પ્રતિસાદ સારાંશ પરત કરવો
- `src/tcp/`：`tcp.mbt` અને `moon.pkg`，`env.tcp` આયાત કરીને TCP પ્રતિભાવનો સારાંશ પાછો આપે છે

**Worker હોસ્ટ સ્તર（`src/worker/`）**

- `src/worker/index.js`：`workerd` એન્ટ્રીપોઇન્ટ અને HTTP રૂટિંગ
- `src/worker/wasm.js`：wasm ઇન્સ્ટાન્સિયેટ કરે છે અને JSPI વડે `fetch` / `tcp` ને વ્રાપ કરે છે
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` વાંચન-લેખન અમલીકરણ
- `src/worker/upstream.js`：`scheduler.wait()` વિલંબવાળું અપસ્ટ્રીમ Worker

**કૉન્ફિગરેશન અને સ્ક્રિપ્ટ્સ（રૂટ ડિરેક્ટરી અને `lib/`）**

- `workerd.capnp`：સ્થાનિક સ્વતંત્ર `workerd` કૉન્ફિગરેશન
- `moon.mod`、`package.json`：MoonBit મોડ્યુલ અને Bun ડિપેન્ડન્સી યાદી
- `build.js` / `lib/build.js`：MoonBit કમ્પાઇલ, `moon-wasm-opt` સંકોચન અને Brotli વોલ્યુમ આંકડા
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：સ્ટેટિક imports ચકાસણી અને `workerd` ઇન્ટિગ્રેશન ટેસ્ટ
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：સ્થાનિક `workerd` અને TCP echo સર્વિસ શરૂ કરે છે
- `dist.js` / `lib/cloudflare.js`：Cloudflare API દ્વારા Worker અપલોડ કરીને ઑનલાઇન સત્યાપન કરે છે

### ટૂલચેઇન વર્ઝન

| ટૂલ | વર્ઝન |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## ચાર、એક પગલે એક પગલે અમલીકરણ

### પગલું 1：પહેલાં ચાલુ કરો

ડિપેન્ડન્સી ઇન્સ્ટોલ કર્યા પછી `./test.js` ચલાવો અને ખાતરી કરો કે સ્થાનિક MoonBit、Bun અને `workerd` ત્રણેય સામાન્ય રીતે સહકાર આપી શકે છે：

```sh
bun install
./test.js
```

ટેસ્ટ પાસ થયા પછી આઉટપુટ નીચે મુજબ હશે：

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

જો વિવિધ રૂટ્સ માટે મેન્યુઅલ રીતે રિક્વેસ્ટ કરવી હોય, તો સ્થાનિક સર્વિસ શરૂ કરવા માટે `./dev.js` ચલાવી શકાય છે. આ સ્ક્રિપ્ટ એકસાથે `127.0.0.1:8787`（HTTP）અને `127.0.0.1:19999`（TCP echo）લિસન કરશે：

```sh
./dev.js
```

ત્યારબાદ `curl` વડે ઇન્ટરફેસ ચકાસી શકાય છે：

```sh
# રનટાઇમ、એક્સપોર્ટ કરેલા ફંક્શન અને JSPI સપોર્ટની સ્થિતિ
curl http://127.0.0.1:8787/

# ચાઇનીઝ પેરામીટર પાસ કરતાં સ્વાગત સ્ટ્રિંગ પાછી મળે છે
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII、ચાઇનીઝ અને Emoji મિશ્રિત સ્ટ્રિંગનું વિશ્લેષણ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST દ્વારા બહુ-પંક્તિ ટેક્સ્ટનું આવજા-જવાબ
curl -X POST --data-binary 'line1
નમસ્તે 👋' http://127.0.0.1:8787/echo

# JSPI દ્વારા અસિંક્રોનસ રીતે અપસ્ટ્રીમ વિલંબ ઇન્ટરફેસને રિક્વેસ્ટ કરો
curl 'http://127.0.0.1:8787/fetch'

# JSPI અને connect() દ્વારા સ્થાનિક 19999 પોર્ટની TCP echo સર્વિસને રિક્વેસ્ટ કરો
curl 'http://127.0.0.1:8787/tcp'

# TCP દ્વારા example.com:80 ને મૂળભૂત HTTP/1.0 રિક્વેસ્ટ મોકલો
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

રિપોઝિટરીનો કોડ <https://mooncf-app.5kk.workers.dev/> પર પણ ડિપ્લોય કરવામાં આવ્યો છે；ઉપરોક્ત કમાન્ડમાં `http://127.0.0.1:8787` ને ઑનલાઇન સરનામીથી બદલીને સીધો ઍક્સેસ કરી શકાય છે（ઑનલાઇન TCP ની મર્યાદાઓ માટે પગલું 4 જુઓ）.

### પગલું 2：સ્ટ્રિંગ ઝીરો-કોપી（JS String Builtins）

JS String Builtins વિના，JS અને Wasm વચ્ચે સ્ટ્રિંગ આદાન-પ્રદાન માટે લિનિયર મેમરીમાં એન્કોડિંગ-ડિકોડિંગ અને કોપી કરવી પડે છે. આ સુવિધા સક્રિય કર્યા પછી，MoonBit નો `String` સીધો V8 ના નેટિવ JS સ્ટ્રિંગ રેફરન્સ સાથે મેળ ખાય છે；ફંક્શન પેરામીટર પાસ કરવા、પ્રતિભાવ અને સ્ટ્રિંગ જોડાણમાં હવે લિનિયર મેમરી કોપી થતી નથી.

રૂટ પેકેજ કૉન્ફિગરેશન ફાઇલ `src/moon.pkg` નીચે મુજબ છે：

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

`foreign_library` દર્શાવે છે કે રૂટ પેકેજ હોસ્ટ દ્વારા કૉલ કરવા માટેના લાઇબ્રેરી મોડ્યુલ તરીકે કમ્પાઇલ થાય છે. સબપેકેજ `src/text/moon.pkg`、`src/fetch/moon.pkg` અને `src/tcp/moon.pkg` ને `pkgtype(kind: "library")` તરીકે જાહેર કરવામાં આવ્યા છે અને સમાન `wasm-gc` લિંક વિકલ્પો કૉન્ફિગર કરવામાં આવ્યા છે.

`src/app.mbt` `#export_name(...)` વડે એન્ટ્રી ફંક્શન એક્સપોર્ટ કરે છે，જ્યારે `src/text/text.mbt` સીધા સ્ટાન્ડર્ડ સ્ટ્રિંગ મેથડ્સનો ઉપયોગ કરે છે：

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

`"Hello 世界 👋"` પાસ કરતાં `/analyze` નીચેનું મૂલ્ય પાછું આપે છે：`code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` 2 UTF-16 કોડ યુનિટ્સ રોકે છે，તેથી `length()` `11` છે，Unicode કોડ પોઇન્ટ અનુસાર ગણાયેલ `char_length()` `10` છે，અને `rev()` પણ પ્રોક્સી પેરને ખરાબ કરતું નથી.

હોસ્ટ સાઇડે `workerd.capnp` માં સુસંગતતા ફ્લેગ ચાલુ કરવો જરૂરી છે：

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

જો આ ફ્લેગ ગેરહાજર હોય，તો `workerd` `wasm:js-string` ને સામાન્ય import તરીકે શોધશે，જેના કારણે ઇન્સ્ટાન્સિયેશન નિષ્ફળ જશે.

`lib/wasm.js` વડે `_build/mooncf.wasm` નું વિશ્લેષણ કરતાં તમામ સ્ટેટિક imports જોઈ શકાય છે：

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 સ્ટ્રિંગ કોન્સ્ટન્ટ global
```

જ્યારે `workerd` રનટાઇમ દરમિયાન `GET /` એક્સેસ કરવામાં આવે છે，ત્યારે `WebAssembly.Module.imports()` માત્ર `env` પાછું આપે છે，કારણ કે builtins અને સ્ટ્રિંગ કોન્સ્ટન્ટ embedder દ્વારા સીધા જ પૂરા પાડવામાં આવ્યા છે.

### પગલું 3：અસિંક્રોનસ `fetch`（JSPI）

`moonbitlang/core/async` માં હાલમાં `wasm-gc` ઇવેન્ટ લૂપ અમલીકરણ નથી，તેથી સીધું `@async.sleep` કૉલ કરતાં `sleep() is unimplemented on WASM backend` એરર આવે છે. આ પ્રોજેક્ટ અસિંક્રોનસ I/O જોડવા માટે JSPI નો ઉપયોગ કરે છે：MoonBit સાઇડ સિંક્રોનસ ફંક્શન લેખન જાળવી રાખે છે，અને રાહ જોવાના સમયગાળા દરમિયાન V8 Wasm કૉલ સ્ટેકને સ્પેન્ડ અને રિઝ્યુમ કરે છે.

પહેલાં `src/fetch/fetch.mbt` માં સિન્ક્રોનસ સિગ્નેચર પ્રમાણે હોસ્ટ ઇમપોર્ટ ફંક્શન `env.fetch` ઘોષિત કરો:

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

તે પછી `src/worker/wasm.js` માં બંને બાજુ JSPI વ્રેપિંગ તૈયાર કરો: એસિન્ક્રનસ ઇમપોર્ટને `WebAssembly.Suspending` વડે વ્રેપ કરો, અને એસિન્ક્રનસ એન્ટ્રીપોઈન્ટને `WebAssembly.promising` દ્વારા `Promise` રિટર્ન કરતું ફંક્શન તરીકે એક્સપોર્ટ કરો:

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

સસ્પેન્ડ અને રિસ્યુમ પ્રક્રિયાની ચકાસણી માટે, `src/worker/upstream.js` માં `await scheduler.wait(ms)` વાપરવાથી વાસ્તવિક એસિન્ક્રનસ ડેલે બને છે:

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

જ્યારે `/fetch?path=/delay?ms=300&text=...` રિક્વેસ્ટ થાય છે, ત્યારે V8 `fetchSummary` દ્વારા Wasm માં પ્રવેશ કરે છે, `host_fetch` કૉલ `Suspending` ઇમપોર્ટ પર ટકરે છે અને વર્તમાન સ્ટેક ફ્રેમ સસ્પેન્ડ થાય છે; `upstream.js` નો રિસ્પોન્સ પાછો આવ્યા પછી, V8 સ્ટેક ફ્રેમ રિસ્યુમ કરે છે, `summarize` ચલાવવાની ચાલુ રાખે છે અને છેલ્લે `Promise` ની પૂર્તિ કરે છે.

### પગલું 4: નેટિવ TCP (`cloudflare:sockets`)

આઉટબાઉન્ડ TCP એ જ JSPI મિકેનિઝમનો પુનઃવહાર કરે છે. `src/tcp/tcp.mbt` માં `host_tcp` ઇમપોર્ટ ઘોષિત છે અને પ્રથમ 64 અક્ષરો કપીને સારાંશ પાછો આપે છે:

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

`src/worker/tcp.js` માં Cloudflare Workers નો `connect()` કૉલ કરીને કન્નેક્શન બનાવે છે અને સ્ટ્રીમ ડેટા રીડ/રાઈટ કરે છે, એકવાર રીડની મર્યાદા `MAX_BYTES = 65536` છે, અને પૂરતી બિનિયામ `finally` માં સોકેટ બંધ કરવામાં આવે છે:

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

`src/worker/wasm.js` માં `tcpExchange` ને `try/catch` ઉમેરાયું છે, કન્નેક્શન એરર થાય તો MoonBit ને `"TCP_ERROR: <એરર માહિતી>"` પાછું મોકલવામાં આવે છે.

લોકલ રનિંગ માટે `workerd` ને લોકલ લૂપબેક અને નેટવર્ક ઍક્સેસની પરવાનગી જોઈએ છે. `workerd.capnp` માં `internet` સર્વિસ कॉનફિગ્યુર કરેલી છે:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

સાથેનું `lib/tcp-server.js` `127.0.0.1:19999` પર લિસ્ટન કરે છે, ડેટા મળ્યા પછી `"echo:" + payload` પાછું લખે છે અને કન્નેક્શન બંધ કરે છે. લોકલ સ્ટેન્ડઆલન `workerd` નીચે `/tcp` ટેસ્ટ બધા પસાર થાય છે; વર્તમાન ટેસ્ટ એકાઉન્ટ પર Cloudflare પ્રોડ માં `connect()` ચલાવવાથી `TCP_ERROR: proxy request failed` વાપસ થાય છે, તેથી `./dist.js` ડિફોલ્ટ તરીકે પ્રોડ TCP ચેક સ્કિપ કરે છે, `CF_TEST_TCP=1 ./dist.js` વડે ફોર્સ રન કરી શકાય.

### પગલું 5: સાઈઝ ઓપ્ટિમાઈઝેશન (`moon-wasm-opt`)

`lib/build.js` `release` કમ્પાઈલ કર્યા પછી MoonBit ટૂલચેઈન સાથે આવેલા `moon-wasm-opt` (Binaryen 125) ની કૉલ કરીને બીજા તબક્કાનું ઓપ્ટિમાઈઝેશન કરે છે:

| તબક્કો | સાઈઝ |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB ઘટાડો, 35.9% ઘટાડો) |
| Brotli કમ્પ્રેશન પછી | `1.8 KB` |

વપરાતા કમાન્ડ નીચે મુજબ છે:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

પરામિત્રોનું કાર્ય ત્રણ જૂથમાં વહેંચાયેલું છે:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, રિફરન્સ ટાઈપ્સ અને મલ્ટી-રિટર્ન-વેલ્યુ સપોર્ટ ચાલુ કરે છે.
- `-O4 --converge`: સૌથી ઊંચા સ્તરનું ઓપ્ટિમાઈઝેશન અને સાઈઝ બદલાતું ન રહે ત્યાં સુધી ઇટરેટ કરે છે.
- `--strip-debug --strip-producers --strip-target-features`: ડીબગિંગ માહિતી અને નોન-રનટાઈમ મેટાડેટા સેગ્મેન્ટ્સ દૂર કરે છે.

બે પ્રકારના પાસ એનબલ કરી શકાતા નથી: `--gto` / `--remove-unused-types` / `--type-merging` માટે `--closed-world` ધારણા જોઈએ, જે હોસ્ટ `imports` ધરાવતા લિબ્રેરી મોડ્યુલનો નાશ કરે છે; `--minify-imports` ઇમપોર્ટ નામ બદલી દે છે, જે `workerd` ના મોડ્યુલ અને બિલ્ટ-ઇન બાઇન્ડિંગ સંમતિનો ખોરાચ કરે છે.

### પગલું 6: રૂટિંગ, ટેસ્ટિંગ અને ડિપ્લોયમેન્ટ

#### HTTP રૂટિંગ

| મેથડ | પાથ | વર્ણન |
| --- | --- | --- |
| `GET` | `/` | રનટાઈમ, wasm exports અને JSPI સપોર્ટ માહિતી |
| `GET` | `/hello?name=World` | સ્ટ્રિંગ MoonBit માં પસાર થઈ ગ્રીટિંગ્સ બનાવ્યા પછી પાછું આવે |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 લંબાઈ, કોડપોઇન્ટ સંખ્યા, પ્રથમ અક્ષર, પ્રથમ 3 અક્ષરો, ઉલટાપાટી પરિણામ |
| `POST` | `/echo` | રિક્વેસ્ટ બોડી સ્ટ્રિંગ રાઉન્ડ-ટ્રિપ (non-POST માટે `405` વાપસ) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI દ્વારા અપસ્ટ્રીમ `UPSTREAM.fetch` કૉલ કરે છે |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI દ્વારા `cloudflare:sockets` કૉલ કરે છે |
| અન્ય | અન્ય પાથ | `404` `{ error: "not_found" }` વાપસ |

#### ઓટોમેટેડ ટેસ્ટિંગ અને ડિપ્લોયમેન્ટ

`./test.js` ક્રમશઃ ત્રણ પગલાંની ચકાસણી પૂર્ણ કરે છે: બિલ્ડ અને સાઈઝ ઘટાડાની યાચ્ચા, `wasm:js-string` ના 5 exports અને `wasm:js/string-constants` કોનસ્ટન્ટ્સનું સ્ટેટિક ચેક, `workerd` અને લોકલ TCP echo સર્વિસ શરૂ કરી `lib/cases.js` માંના બધા HTTP/JSPI/TCP કેસ ચલાવે છે.

પ્રોડ ડિપ્લોયમેન્ટ `./dist.js` અને `lib/cloudflare.js` દ્વારા Cloudflare Workers REST API v4 ની સીધી કૉલ થઈને પૂર્ણ થાય છે, `wrangler` ઇન્સ્ટોલ કરવાની જરૂર નથી. ડિપ્લોય કરતા પહેલાં `~/.config/token/cf.js` માં (અથવા `CF_CONFIG` વડે પાથ ઊર્દ્ધાર્જિત કરીને) `CF_ID` અને `CF_TOKEN` એક્સપોર્ટ કરો:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers સંપાદન અધિકાર ધરાવતું API Token";
```

`./dist.js` ચલાવ્યા પછી, સ્ક્રિપ્ટ `.wasm` ફરીથી કમ્પાઇલ અને ઑપ્ટિમાઇઝ કરશે, `mooncf-upstream` અને `mooncf-app` અપલોડ કરીને `UPSTREAM` સાથે બાઇન્ડ કરશે, બંને માટે `workers.dev` સબડોમેઇન સક્રિય કરશે, અને ત્યારબાદ ઑનલાઇન સરનામાં પર `onlineCases` ચકાસણી કરશે.

#### સામાન્ય કમાન્ડ્સ

| કમાન્ડ | વિવરણ |
| --- | --- |
| `bun install` | ડિપેન્ડન્સીઝ ઇન્સ્ટોલ કરો (`workerd` સહિત) |
| `./build.js` | `.wasm` અને Brotli કદનું બિલ્ડ, ઑપ્ટિમાઇઝ અને આઉટપુટ કરો |
| `./test.js` | બિલ્ડ, સ્ટેટિક imports અને લોકલ ઇન્ટિગ્રેશન ટેસ્ટ ચલાવો |
| `./dev.js` | લોકલ `workerd` (`127.0.0.1:8787`) અને TCP echo સેવા (`127.0.0.1:19999`) શરૂ કરો |
| `./dist.js` | Cloudflare પર પ્રકાશિત કરો અને ઑનલાઇન ચકાસણી ચલાવો |
| `CF_TEST_TCP=1 ./dist.js` | પ્રકાશિત કરો અને ઑનલાઇન TCP ચકાસણી ફરજિયાત રીતે ચલાવો |

## પાંચ, આગામી યોજનાઓ

હાલના પ્રોજેક્ટમાં `wasm-gc`, JS String Builtins, JSPI અને `cloudflare:sockets` ના સહકારી ઉપયોગની પદ્ધતિનું સત્યાપન થઈ ચૂક્યું છે. આગળ આ આધારે ક્ષમતાઓને સ્વતંત્ર PostgreSQL અને Redis ક્લાઇન્ટ લાઇબ્રેરીઓ તરફ વિસ્તારવાની યોજના છે:

1. **બાઇટસ્ટ્રીમ ટ્રાન્સમિશન લેયર (`mooncf/socket`)**: હાલના એકવારના ટેક્સ્ટ રિક્વેસ્ટને લાંબી કનેક્શન બાઇનરી બાઇટસ્ટ્રીમ (`Bytes` / `Uint8Array`) રીડ-રાઇટ બ્રિજમાં રૂપાંતરિત કરો, જે `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` અપગ્રેડ અને ટાઇમઆઉટ હેન્ડલિંગને સપોર્ટ કરે.
2. **Redis ક્લાઇન્ટ (`mooncf/redis`)**: શુદ્ધ MoonBit દ્વારા RESP2 / RESP3 સ્ટ્રીમિંગ પાર્સિંગ અને એન્કોડિંગ અ
3. **PostgreSQL ક્લાઇન્ટ (`mooncf/pg`)**: શુદ્ધ MoonBit દ્વારા Wire Protocol v3 ની અમલીકરણ, જેમાં `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 પ્રમાણીકરણ, Simple/Extended Query પરિમાણિત ક્વેરીઓ, ટ્રાન્ઝેક્શન અને સામાન્ય ટાઇપ ડિકોડિંગનો સમાવેશ થાય છે.

## છ, સંદર્ભ સામગ્રી

- [MoonBit અધિકૃત બ્લોગ: JS String Builtins સમર્થન માહિતી](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit અધિકૃત ડોક્યુમેન્ટેશન](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC પ્રસ્તાવ રિપોઝિટરી](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins પ્રસ્તાવ](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) પ્રસ્તાવ](https://github.com/WebAssembly/js-promise-integration)
- [V8 અધિકૃત બ્લોગ: WebAssembly JSPI API નો પરિચય](https://v8.dev/blog/jspi)
- [Cloudflare workerd ઓપન-સોર્સ રિપોઝિટરી](https://github.com/cloudflare/workerd)
- [Cloudflare Workers ડોક્યુમેન્ટેશન: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers ડોક્યુમેન્ટેશન: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf ઓનલાઇન ડેમો એડ્રેસ](https://mooncf-app.5kk.workers.dev/)
