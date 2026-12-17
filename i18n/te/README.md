# mooncf

MoonBit `wasm-gc` మరియు స్వతంత్ర `workerd` యొక్క కనిష్ట ప్రయోగత్మక ప్రాజెక్ట్. ప్రస్తుతం HTTP రూటింగ్, JS String Builtins జీరో-కోపీ స్ట్రింగ్‌లు, JSPI అసింక్ `fetch` మరియు `cloudflare:sockets` TCP కనెక్షన్‌లు పనిచేస్తున్నాయి; అప్టిమైజేషన్ తర్వాత `.wasm` సైజు 4.0 KB (Brotli సంపీడన తర్వాత 1.8 KB).

ఈ బేస్‌లైన్ పై, తదుపరి దశలో Cloudflare `connect()` ఆధారంగా MoonBit `wasm-gc` కే PostgreSQL (Wire Protocol v3) మరియు Redis (RESP2 / RESP3) నేటివ్ కనెక్షన్ లైబ్రరీలను ప్యాకేజ్ చేయబడుతుంది.

## మొదటి, పీఠిక

Cloudflare Workers మరియు దాని ఓపెన్‌సోర్స్ రన్‌టైమ్ `workerd` V8 Isolates మీద పనిచేస్తాయి; స్క్రిప్ట్ ప్యాకేజ్ సైజు మరియు కోల్డ్-స్టార్ట్ వ్యయం పైన కఠిన పరిమితులు ఉన్నాయి. ఇటువంటి వాతావరణంలో JavaScript కాని భాషను పరిచేయడం గతంలో మూడు అడ్డుంకियों ద్వారా ఆగిపోయేది:

- **రన్‌టైమ్ సైజు**: గార్బేజ్ కలక్షన్ ఉన్న భాషలు (ఉదా. Go) సాధారణంగా రన్‌టైమ్‌ను GC సహా `.wasm` లో ప్యాక్ చేస్తాయి, సైజు అనేక MBలకు చేరుతుంది; Rust సైజు తక్కువగా ఉన్నా, బిజినెస్ లాజిక్‌లో ownership మరియు `wasm-bindgen` గ్లూ తర్కం హ్యాండిల్ చేయవలసి ఉంటుంది.
- **స్ట్రింగ్ కోడింగ్/డికోడింగ్ ఖర్చు**: సంప్రదాయ Wasm‌లో నేటివ్ స్ట్రింగ్ టైప్ లేదు; ప్రతి JS మరియు Wasm మధ్య స్ట్రింగ్ పంపినప్పుడు లీనియర్ మెమరీలో UTF-8 / UTF-16 మార్పిడి మరియు మెమరీ కోపీంగ్ జరుగుతుంది.
- **అసింక్ I/O అడాప్టేషన్**: ఎడ్జ్ లాజిక్ `fetch` మరియు నెట్‌వర్క్ కనెక్షన్‌లపై ఎక్కువ ఆధారపడుతుంది; సంప్రదాయ సింక్ Wasm JS `Promise` నేరుగా వేచి ఉండలేదు, Asyncify ఇంస్ట్రుమెంటేషన్ వాడితే ఉత్పత్తి సైజు మరింత పెరుగుతుంది.

MoonBit మరియు మూడు WebAssembly ఫీచర్లు ఈ మూడు రకాల సమస్యలను ఒకేసరి పరిష్కరిస్తాయి:

- **WasmGC**: ఆబ్జెక్ట్ లే‌అవుట్ మరియు గార్బేజ్ కలక్షన్‌ను హోస్ట్ V8 ఇంజిన్ కి నేరుగా అప్పగిస్తారు, `.wasm` లో రన్‌టైమ్ ప్యాక్ చేయ అవసరం లేదు.
- **JS String Builtins**: `wasm:js-string` మరియు `wasm:js/string-constants` ద్వారా, MoonBit `String` నేరుగా V8 లోని JS స్ట్రింగ్ ఆబ్జెక్ట్‌గా మ్యాప్ అవుతుంది, జీరో-కోపీ పార్మీటర్ పాస్ మరియు రిటర్న్‌లను సాధ్యం చేస్తుంది.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` మరియు `WebAssembly.promising` ద్వారా, V8 Wasm కాలేషన్ స్టాక్‌ను స్పాండ్ మరియు రెజ్యూమ్ చేస్తుంది, MoonBit సాధారణ సింక్ లేఖనంతో హోస్ట్ అసింక్ APIలను పిలవగలుగుతుంది.

ప్రాచీన `workerd` స్టాటిక్ `.wasm` మోడ్యూల్‌లను లోడ్ చేసినప్పుడు JS String Builtins కోసం అవసరమైన కంపైలేషన్ ఆప్షన్‌లు అందించేది లేదు, ఫలితంగా `wasm:js-string` ఉన్న మోడ్యూల్ ఇన్స్టాన్షియేషన్ విఫలమైంది. కొత్త `workerd` (ఈ వ్యాసంలో ధృవీకరించిన వెర్షన్ `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` కాంపాటిబిలిటీ ఫ్లాగ్‌ను జోడించి, JSPIని నేటివ్‌గా అందిస్తుంది, ఈ కంబో లోకల్ మరియు ప్రొడ్ వాతావరణంలో పూర్తిగా పనిచేస్తుంది.

## రెండోది, లక్ష్యాలు

1. నేరుగా విభజించగలిగిన మరియు పునర్నిర్మాణం చేయగలిగిన MoonBit `wasm-gc` + `workerd` కనిష్ట ప్రాజెక్ట్ టెంప్లేట్‌ను అందించడం.
2. `JS String Builtins` ASCII, చైనీస్ మరియు Emoji సర్వే ప్యార్లు మీద జీరో-కోపీ యూనివర్సాలిటీని ధృవీకరించడం.
3. JSPI ద్వారా అసింక్ `fetch` మరియు `cloudflare:sockets` అవుట్‌బౌండ్ TCP కనెక్షన్‌లను బ్రిడ్జ్ చేయడం ధృవీకరించడం.
4. `moon-wasm-opt` సైజ్ ట్రిమింగ్ పారామితులు, లోకల్ ఆటోమేషన్ టెస్ట్‌లు మరియు Cloudflare API పబ్లిష్ స్క్రిప్ట్‌లను అందించడం; తదుపరి PostgreSQL / Redis కనెక్షన్ లైబ్రరీ ప్యాకేజింగ్‌కు పునాది వేయడం.

## మూడోది, నిర్మాణం మరియు టూల్‌ఛేయిన్

### అభివృద్ధి సంబంధం

```mermaid
flowchart TD
    Client["HTTP Client (curl / బ్రౌజర్)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP రూటింగ్"]
        WasmJS["src/worker/wasm.js — JSPI ప్యాకేజింగ్ (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"ఎగుమతి ఫంక్షన్‌లు పిలవడం"| WasmJS
        WasmJS <-->|"జీరో-కోపీ String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI స్థంభన/పునరుద్ధరణ)"| Upstream
        Wasm -.->|"env.tcp (JSPI స్థంభన/పునరుద్ధరణ)"| TcpJS
    end

    TcpJS -->|"connect() అవుట్‌బౌండ్ TCP"| TcpSrv["TCP సేవ (127.0.0.1:19999 / పబ్లిక్ నెట్‌వర్క్)"]
```

`index.js` రిక్వెస్టులను అనుమానించడం మరియు రూటింగ్‌ను విభజించడం బాధ్యత వహిస్తుంది; `wasm.js` `.wasm` ని ఇన్స్టాన్షియేట్ చేసి JSPI ద్వారా అసింక్ సామర్థ్యాలను బ్రిడ్జ్ చేస్తుంది; స్ట్రింగ్ ప్రాసెసింగ్ మరియు ఫలితాల అసెంబ్లీ `_build/mooncf.wasm` లో అమలు అవుతుంది.

### డైరెక్టరీ జాబితా

**MoonBit సోర్స్ కోడ్ (`src/`)**

- `src/moon.pkg`: రూట్ ప్యాకేజ్ కాన్ఫిగరేషన్, `foreign_library` టైప్ మరియు `wasm-gc` లింకింగ్ ఆప్షన్‌లను ప్రకటిస్తుంది
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` ని ఎగుమతి చేస్తుంది
- `src/text/`: `text.mbt` మరియు `moon.pkg`, స్ట్రింగ్ కంభినేషన్ మరియు Unicode విశ్లేషణ
- `src/fetch/`: `fetch.mbt` మరియు `moon.pkg`, `env.fetch`ని ఇంపోర్ట్ చేసి రిస్పాన్స్ సారాంశాన్ని తిరిగి ఇస్తుంది
- `src/tcp/`:`tcp.mbt` మరియు `moon.pkg`, `env.tcp` import చేసి TCP సమాధాన సారాంశాన్ని తిరిగి ఇస్తుంది

**Worker హోస్ట్ పొర (`src/worker/`)**

- `src/worker/index.js`:`workerd` ఎంట్రీ మరియు HTTP రూటింగ్
- `src/worker/wasm.js`:wasmను ఉదాహరణగా రూపొందించి, JSPIతో `fetch` / `tcp`ను అంధీకరిస్తుంది
- `src/worker/tcp.js`:`cloudflare:sockets` `connect()` పాఠన-రాయుతూ అమలు
- `src/worker/upstream.js`:`scheduler.wait()` వాయిదాతో పైమీమాన్ Worker

**సెట్టింగ్లు మరియు స్క్రిప్టులు (మూల డైరెక్టరీ మరియు `lib/`)**

- `workerd.capnp`:ప్రాదేశిక స్వతంత్ర `workerd` సెట్టింగ్
- `moon.mod`,`package.json`:MoonBit మోడ్యూల్ మరియు Bun ఆధారపడే జాబితా
- `build.js` / `lib/build.js`:MoonBitని కంపైల్ చేయడం, `moon-wasm-opt` సంగ్రహణ మరియు Brotli పరిమాణ గణనలు
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`:స్థిర imports తనిఖీ మరియు `workerd` ఇంటిగ్రేషన్ పరీక్షలు
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`:ప్రాదేశిక `workerd`ను మరియు TCP echo సర్వీసును ప్రారంభించడం
- `dist.js` / `lib/cloudflare.js`:Cloudflare API ద్వారా Workerను అప్లోడ్ చేసి ఆన్‌లైన్ ధృవీకరణ చేయడం

### టూల్‌చైన్ వర్షన్

| టూల్ | వర్షన్ |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## నాలుగు, దశలవారీగా అమలు

### 1వ దశ: ముందుగా పనిచేయేలా చేయండి

ఆధారాలను స్థాపించిన తర్వాత `./test.js`ను పనిచేయించి, ప్రాదేశిక MoonBit, Bun మరియు `workerd` అన్నీ సహజంగా సహకరిస్తున్నాయని నిర్ధారించండి:

```sh
bun install
./test.js
```

పరీక్షలు విజయం సాధించిన తర్వాత ఈ క్రింది విధంగా అబ్బరుతుంది:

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

మార్గధర్లును మోహరించేలా డిమాండ్ చేయవలెనంటే, `./dev.js`ను పనిచేయించి ప్రాదేశిక సర్వీసును ప్రారంభించవచ్చు. ఆ స్క్రిప్ట్ `127.0.0.1:8787` (HTTP) మరియు `127.0.0.1:19999` (TCP echo) రెండూను ఏకసమాయంగా వినియోగిస్తుంది:

```sh
./dev.js
```

తర్వాత `curl`తో ఇంటర్‌ఫేస్‌ను ధృవీకరించవచ్చు:

```sh
# రన్నైమ్, ఎగుమతి ఫంక్షన్లు మరియు JSPI మద్దతు స్థితి
curl http://127.0.0.1:8787/

# చైనీస్ పారామితిని అందించి, స్వాగత స్ట్రింగ్‌ను తిరిగి ఇవ్వడం
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, చైనీస్ మరియు Emoji కలిపిన స్ట్రింగ్ విశ్లేషణ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST బహు-వరుస వచనం రౌండ్‌ట్రీప్
curl -X POST --data-binary 'line1
నమస్కారం 👋' http://127.0.0.1:8787/echo

# JSPI ద్వారా అసింక్ రిక్వెస్ట్‌తో పైమీమాన్ వాయిదా ఇంటర్‌ఫేస్‌ను డిమాండ్ చేయడం
curl 'http://127.0.0.1:8787/fetch'

# JSPI మరియు connect() ద్వారా ప్రాదేశిక 19999 పోర్ట్ TCP echo సర్వీసును డిమాండ్ చేయడం
curl 'http://127.0.0.1:8787/tcp'

# TCP ద్వారా example.com:80కి మూల HTTP/1.0 రిక్వెస్ట్‌ను పంపడం
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

రిపోసిటరీ కోడ్‌ను <https://mooncf-app.5kk.workers.dev/>కు కూడా డిప్లాయ్ చేశారు; పై ఉదహరించిన కమాండ్‌లలోని `http://127.0.0.1:8787`ను ఆన్‌లైన్ అడ్రస్తో మార్చితేనేరుగా ప్రాప్యత చేయవచ్చు (ఆన్‌లైన్ TCP పరిమితుల కోసం 4వ దశను చూడండి).

### 2వ దశ: స్ట్రింగ్ జీరో-కోపీ (JS String Builtins)

JS String Builtins లేనప్పుడు, JS మరియు Wasm మధ్య స్ట్రింగ్‌లను మార్పిడి చేయడానికి లీనియర్ మెమరీ ద్వారా ఎన్‌కోడింగ్ మార్పిడి మరియు కాపీ అవసరం. ఆ ఫీచర్‌ను ప్రారంభించిన తర్వాత, MoonBit యొక్క `String` నేరుగా V8 యొక్క మూల JS స్ట్రింగ్ రెఫరెన్స్‌కు అనుగుణంగా ఉంటుంది; ఫంక్షన్ పారామితులు, రిటర్న్ మరియు స్ట్రింగ్ కాట్‌కట్‌లు అన్నీ మళ్ళీ లీనియర్ మెమరీని కాపీ చేయవు.

మూల్ ప్యాకేజ్ సెట్టింగ్ ఫైల్ `src/moon.pkg` అబ్బరుతుంది:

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

`foreign_library` అంటే మూల్ ప్యాకేజ్‌ను హోస్ట్ ప్రయోగించడానికి లైబ్రరీ మోడ్యూల్‌గా కంపైల్ చేస్తుంది అని సూచిస్తుంది. సబ్‌ప్యాకేజ్‌లు `src/text/moon.pkg`, `src/fetch/moon.pkg` మరియు `src/tcp/moon.pkg` లను `pkgtype(kind: "library")`గా ప్రకటించారు, మరియు ఒకే `wasm-gc` లింకింగ్ ఆప్షన్‌లను అమలు చేశారు.

`src/app.mbt` `#export_name(...)` ఉపయోగించి ఎంట్రీ ఫంక్షన్‌ను ఎగుమతి చేస్తుంది, `src/text/text.mbt` స్థానీయ స్టాండర్డ్ స్ట్రింగ్ మెథడ్‌లను నేరుగా ఉపయోగిస్తుంది:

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

`"Hello 世界 👋"`ను అందించినప్పుడు, `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`ను తిరిగి ఇస్తుంది. Emoji `👋` 2 UTF-16 కోడ్ యూనిట్లను ఆక్రమిస్తుంది, కాబట్టి `length()` `11`, Unicode కోడ్ పాయింట్ల ప్రకారం లెక్కించిన `char_length()` `10`, మరియు `rev()` సర్రిజేట్ జతలను విడదీయదు.

హోస్ట్ వైపు `workerd.capnp`లో ఐక్యత ఫ్లాగ్‌ను తప్పనిసరిగా ప్రారంభించాలి:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

ఆ ఫ్లాగ్ లేనప్పుడు, `workerd` `wasm:js-string`ను సాధారణ importగా శోధిస్తుంది, దీనివల్ల ఉదాహరణీకరణ విఫలమవుతుంది.

`lib/wasm.js`తో `_build/mooncf.wasm`ను విశ్లేషించినప్పుడు అన్ని స్థిర imports కనిపిస్తాయి:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 స్ట్రింగ్ స్థిరాంక global
```

`workerd` రన్నైమ్‌లో `GET /`ను అనుసరించినప్పుడు, `WebAssembly.Module.imports()` మాత్రమే `env`ను తిరిగి ఇస్తుంది, ఎందుకంటే builtins మరియు స్ట్రింగ్ స్థిరాంకాలను embedder ఇప్పటికే నేరుగా అందిస్తుంది.

### 3వ దశ: అసింక్ `fetch` (JSPI)

`moonbitlang/core/async` ప్రస్తుతం `wasm-gc` ఈవెంట్ లూప్ అమలు కలిగి లేదు; `@async.sleep`ను నేరుగా పిలవగా `sleep() is unimplemented on WASM backend` దోషం వస్తుంది. ఈ ప్రాజెక్టు JSPI ద్వారా అసింక్ I/Oను కలుపుతుంది: MoonBit వైపు సింక్‌రనస్ ఫంక్షన్ రచనను నిలుపుకుంటుంది, ఆగమన సమయంలో V8 Wasm కాల్ స్టాక్‌ను పరిత్రమిస్తుంది మరియు కోలుస్తుంది.

ముందుగా `src/fetch/fetch.mbt`లో సమకాలిక సంతకాన్ని అనుసరించి హోస్ట్ ఇంపోర్ట్ ఫంక్షన్ `env.fetch`ను ప్రకటించండి:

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

తర్వాత `src/worker/wasm.js` రెండు వైపులా JSPI వ్రాప్‌ను పూర్తి చేయండి: అసింక్ ఇంపోర్ట్‌లను `WebAssembly.Suspending` తో వ్రాప్ చేయడం, అసింక్ ఎంట్రీని `WebAssembly.promising` ద్వారా `Promise` తిరిగి ఇచ్చే ఫంక్షన్‌గా ఎగుమతి చేయడం:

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

సస్పెండ్ మరియు రెస్టోర్ ప్రక్రియను ధృవీకరించడానికి, `src/worker/upstream.js` లో `await scheduler.wait(ms)` ఉపయోగించి నిజమైన అసింక్ వాయిదాను రూపొందించడం:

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

`/fetch?path=/delay?ms=300&text=...` అభ్యర్థన చేసినప్పుడు, V8 `fetchSummary` ద్వారా Wasm లోకి ప్రవేశించి `host_fetch` ని పిలుస్తుంది, `Suspending` ఇంపోర్ట్‌ను పట్టుకొని ప్రస్తుత స్ట్యాక్ ఫ్రేమ్‌ను సస్పెండ్ చేస్తుంది; `upstream.js` సమాధానం వచ్చిన తర్వాత, V8 స్ట్యాక్ ఫ్రేమ్‌ను పునరుద్ధరించి `summarize` అమలు కొనసాగించి చివరికి `Promise` ని నిలబరుస్తుంది.

### 4వ దశ: నేటివ్ TCP (`cloudflare:sockets`)

అవుట్‌బౌండ్ TCP అదే JSPI యంత్రాంగాన్ని పునర్వినియోగం చేస్తుంది. `src/tcp/tcp.mbt` లో `host_tcp` ఇంపోర్ట్‌ను వివరించి, మొదటి 64 అక్షరాలను తీసుకొని సారాంశాన్ని తిరిగి ఇస్తుంది:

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

`src/worker/tcp.js` Cloudflare Workers యొక్క `connect()` ని పిలిచి కనెక్షన్‌ను ఏర్పాటు చేసి స్ట్రీమ్ డేటాను చదువుతుంది/లిఖిస్తుంది, ఒకసారి చదవడం పరిమితి `MAX_BYTES = 65536`, ముగింపున `finally` లో సాకెట్‌ను మూసివేయడం:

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

`src/worker/wasm.js` లో `tcpExchange` కు `try/catch` చేర్చబడింది; కనెక్షన్ అపవర్తనం సంభవించితే MoonBit కు `"TCP_ERROR: <పొరపాటు సమాచారం>"` తిరిగి ఇస్తుంది.

లోకల్ అమలు కోసం `workerd` కు లోకల్ లూప్‌బ్యాక్ మరియు నెట్‌వర్క్ ప్రాప్యతను అనుమతించడం అవసరం. `workerd.capnp` లో `internet` సర్వీస్‌ను కాన్ఫిగ్యూర్ చేశారు:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

సహాయక `lib/tcp-server.js` `127.0.0.1:19999` పై లిస్టెన్ చేస్తుంది, డేటా రాగానే `"echo:" + payload` తిరిగి రాయడం మరియు కనెక్షన్‌ను మూసివేయడం. లోకల్ స్వేచ్ఛా `workerd` కింద `/tcp` పరీక్షలు అన్నీ విజయవంతం; ప్రస్తుత పరీక్ష ఖాతా Cloudflare ప్రొడక్షన్‌లో `connect()` అమలు చేసినప్పుడు `TCP_ERROR: proxy request failed` తిరిగి ఇస్తుంది, కాబట్టి `./dist.js` డిఫాల్ట్‌గా ప్రొడక్షన్ TCP ధృవీకరణను ఊపేస్తుంది, `CF_TEST_TCP=1 ./dist.js` ద్వారా బలవరంగా అమలు చేయవచ్చు.

### 5వ దశ: పరిమాణం అప్టిమైజేషన్ (`moon-wasm-opt`)

`lib/build.js` `release` కాంపైలేషన్ తర్వాత MoonBit టూల్‌చేన్‌లో ఉన్న `moon-wasm-opt` (Binaryen 125) ని పిలిచి రెండో అప్టిమైజేషన్ చేస్తుంది:

| దశ | పరిమాణం |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB తగ్గింపు, 35.9% తగ్గింపు) |
| Brotli కాంప్రెషన్ తర్వాత | `1.8 KB` |

ఉపయోగించిన కమాండ్లు ఇక్కడ ఉన్నాయి:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

పరామితుల పనితీరు మూడు సమూహాలలో విభజించబడింది:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, రెఫరెన్స్ టైప్స్ మరియు మల్టీ-వాల్యూ తిరిగి ఇవ్వడాన్ని సౌకర్యం చేస్తుంది.
- `-O4 --converge`: అత్యధ స్థాయి అప్టిమైజేషన్ మరియు పరిమాణం మారకుండా ఇటరేట్ చేయడం.
- `--strip-debug --strip-producers --strip-target-features`: డీబగ్ సమాచారం మరియు నాన్-రన్‌టైమ్ మెటాడేటా సెక్షన్‌లను తీసివేయడం.

రెండు రకాల పాస్‌లను యక్తీకరించకూడదు: `--gto` / `--remove-unused-types` / `--type-merging` లకు `--closed-world` అనుమతి అవసరం, హోస్ట్ `imports` తో ఉన్న లైబ్రేరీ మోడ్యూల్‌లను నాచువేస్తుంది; `--minify-imports` ఇంపోర్ట్ పేర్లను మార్చడం వల్ల `workerd` యొక్క మోడ్యూల్ మరియు ఇన్‌బిల్డ్ బైన్డింగ్ ఒప్పందాలను భంగపరుస్తుంది.

### 6వ దశ: రౌటింగ్, పరీక్షలు మరియు రిలీజ్

#### HTTP రౌటింగ్

| పద్ధతి | మార్గం | వివరణ |
| --- | --- | --- |
| `GET` | `/` | రన్‌టైమ్, wasm ఎగుమతులు మరియు JSPI సపోర్ట్ సమాచారం |
| `GET` | `/hello?name=World` | స్ట్రింగ్‌ను MoonBit కు పంపి అభివాదాన్ని సమీకరించి తిరిగి ఇవ్వడం |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 పొడవు, కోడ్ పాయింట్ల సంఖ్య, మొదటి అక్షరం, మొదటి 3 అక్షరాలు, విపరీత ఫలితం |
| `POST` | `/echo` | అభ్యర్థన బాడీ స్ట్రింగ్ రౌండ్‌ట్రిప్ (POST కాకపోతే `405` తిరిగి ఇస్తుంది) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI ద్వారా అప్‌స్ట్రీమ్ `UPSTREAM.fetch` ని పిలుస్తుంది |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI ద్వారా `cloudflare:sockets` ని పిలుస్తుంది |
| ఇతర | ఇతర మార్గాలు | `404` `{ error: "not_found" }` తిరిగి ఇస్తుంది |

#### ఆటోమేటెడ్ పరీక్షలు మరియు రిలీజ్

`./test.js` మూడు దశల ధృవీకరణలను లాక్షణికంగా పూర్తి చేస్తుంది: బిల్డ్ చేసి పరిమాణం తగ్గిందని ధృవీకరించడం, `wasm:js-string` యొక్క 5 ఎగుమతులు మరియు `wasm:js/string-constants` స్థిరరాశులను స్థితిగా తనిఖీ చేయడం, `workerd` మరియు లోకల్ TCP echo సర్వీస్‌ను ప్రారంభించి `lib/cases.js` లోని అన్నీ HTTP/JSPI/TCP కేసులను అమలు చేయడం.

ప్రొడక్షన్ డిప్లాయ్‌మెంట్ `./dist.js` మరియు `lib/cloudflare.js` ద్వారా Cloudflare Workers REST API v4 ని ప్రత్యక్షంగా పిలిచి పూర్తి చేయబడుతుంది, `wrangler` ఇన్‌స్టాలేషన్ అవసరం లేదు. డిప్లాయ్‌మెంట్ ముందు `~/.config/token/cf.js` లో (లేదా `CF_CONFIG` ద్వారా మార్గం నిర్దేశించడం) `CF_ID` మరియు `CF_TOKEN` ని ఎగుమతి చేయండి:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers ఎడిటింగ్ అనుమతులు ఉన్న API Token";
```

`./dist.js` ను నిర్వహించిన తర్వాత, స్క్రిప్ట్ `.wasm` ను మళ్లీ కంపైల్ చేసి ఆప్టిమైజ్ చేస్తుంది, `mooncf-upstream` మరియు `mooncf-app` ను అప్‌లోడ్ చేసి `UPSTREAM` కు బైండ్ చేస్తుంది, రెండింటికీ `workers.dev` సబ్‌డొమైన్‌లను సక్రియం చేస్తుంది, ఆపై ఆన్‌లైన్ చిరునామాలపై `onlineCases` ధృవీకరణను నిర్వహిస్తుంది.

#### తరచుగా ఉపయోగించే కమాండ్‌లు

| కమాండ్ | వివరణ |
| --- | --- |
| `bun install` | డిపెండెన్సీలను ఇన్‌స్టాల్ చేయడం (`workerd` సహా) |
| `./build.js` | `.wasm` మరియు Brotli పరిమాణాలను బిల్డ్ చేసి, ఆప్టిమైజ్ చేసి, అవుట్‌పుట్ చేయడం |
| `./test.js` | బిల్డ్, స్టాటిక్ imports మరియు స్థానిక ఇంటిగ్రేషన్ టెస్ట్‌లను నిర్వహించడం |
| `./dev.js` | స్థానిక `workerd` (`127.0.0.1:8787`) మరియు TCP echo సర్వీస్ (`127.0.0.1:19999`) ను ప్రారంభించడం |
| `./dist.js` | Cloudflare కు పబ్లిష్ చేసి ఆన్‌లైన్ ధృవీకరణను నిర్వహించడం |
| `CF_TEST_TCP=1 ./dist.js` | పబ్లిష్ చేసి ఆన్‌లైన్ TCP ధృవీకరణను బలవంతంగా నిర్వహించడం |

## ఐదు, తదుపరి దశ ప్రణాళిక

ప్రస్తుత ప్రాజెక్ట్ `wasm-gc`, JS String Builtins, JSPI మరియు `cloudflare:sockets` మధ్య సహకార పద్ధతులను ధృవీకరించింది. తదుపరి దీని ఆధారంగా సామర్థ్యాలను స్వతంత్ర PostgreSQL మరియు Redis క్లయింట్ లైబ్రరీలుగా విస్తరించడం ప్రణాళికలో ఉంది:

1. **బైట్‌స్ట్రీమ్ ట్రాన్స్‌మిషన్ లేయర్ (`mooncf/socket`)**: ప్రస్తుత ఏకసారి టెక్స్ట్ రిక్వెస్ట్‌ను లాంగ్-కనెక్షన్ బైనరీ బైట్‌స్ట్రీమ్ (`Bytes` / `Uint8Array`) రీడ్-రైట్ బ్రిడ్జ్‌గా మార్చడం, `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` అప్‌గ్రేడ్ మరియు టైమ్‌అవుట్ నిర్వహణకు మద్దతు ఇవ్వడం.
2. **Redis క్లయింట్ (`mooncf/redis`)**: పూర్తిగా MoonBitతో RESP2 / RESP3 స్ట్రీమింగ్ పార్సింగ్ మరియు ఎన్‌కోడింగ్‌ను అమలు చేయడం, `AUTH` / `HELLO`, స
3. **PostgreSQL క్లయింట్ (``mooncf/pg``)**: వైర్ ప్రోటోకాల్ v3 ను ప్యూర్ MoonBit ద్వారా రూపొందించారు, అందులో ``SSLRequest``, ``StartupMessage``, Cleartext / MD5 / SCRAM-SHA-256 ధృవీకరణ, Simple/Extended Query పరామిత్రికీకరణ క్వెరీలు, వ్యవహారాలు మరియు సాధారణ రకాల డీకోడింగ్ ఉన్నాయి.

## ఆరు, సూచనలు

- [MoonBit అధికారిక బ్లాగ్: JS String Builtins మద్దతు వివరణ](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit అధికారిక దస్త్రాలు](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC ప్రతిపాదన రిపాజిటరీ](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins ప్రతిపాదన](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) ప్రతిపాదన](https://github.com/WebAssembly/js-promise-integration)
- [V8 అధికారిక బ్లాగ్: WebAssembly JSPI API పరిచయం](https://v8.dev/blog/jspi)
- [Cloudflare workerd ఓపన్-సోర్స్ రిపాజిటరీ](https://github.com/cloudflare/workerd)
- [Cloudflare Workers దస్త్రాలు: TCP సాకెట్లు (``cloudflare:sockets``)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers దస్త్రాలు: సమీకరణ ఫ్లాగ్‌లు](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf ఆన్‌లైన్ డెమో లింక్](https://mooncf-app.5kk.workers.dev/)
