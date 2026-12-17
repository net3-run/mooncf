# mooncf

MoonBit `wasm-gc` र स्वतन्त्र `workerd` को न्यूनतम प्रयोगात्मक प्रोजेक्ट। हालसम्म HTTP राउटिङ, JS String Builtins जिरो-कपी स्ट्रिङ, JSPI मार्फत एसिङ्क्रोनस `fetch` र `cloudflare:sockets` TCP कनेक्सन सफलतापूर्वक चलेका छन्। अनुकूलनपछि `.wasm` को आकार 4.0 KB (Brotli कम्प्रेसनपछि 1.8 KB) छ।

यस आधारमा, प्रोजेक्टको अर्को चरणमा Cloudflare `connect()` लाई आधार मानेर MoonBit `wasm-gc` का लागि उपयोग हुने PostgreSQL (Wire Protocol v3) र Redis (RESP2 / RESP3) का नेटिभ कनेक्सन लाइब्रेरीहरू प्याकेज गरिनेछ।

## एक、पृष्ठभूमि

Cloudflare Workers र यसको ओपन-सोर्स रनटाइम `workerd` V8 Isolates मा चल्छन्, जसले स्क्रिप्ट प्याकेजको आकार र कोल्ड स्टार्टको समयमा कडा सीमा लगाउँछन्। यस्तो वातावरणमा गैर-JavaScript भाषा समावेश गर्दा विगतमा मुख्यतः तीन समस्या अड्चन बन्थे:

- **रनटाइमको आकार**: गार्बेज कलेक्सन भएका भाषाहरू (जस्तै Go) ले सामान्यतः रनटाइम र GC दुवैलाई `.wasm` मा समेट्नुपर्छ, जसको आकार प्रायः कैयौँ MB पुग्छ; Rust को आकार सानो भए पनि व्यावसायिक लजिकमा ओनरसिप र `wasm-bindgen` का जाइल कोड सम्हाल्नुपर्छ।
- **स्ट्रिङ एन्कोडिङ-डिकोडिङको खर्च**: परम्परागत Wasm मा नेटिभ स्ट्रिङ प्रकार हुँदैन, त्यसैले JS र Wasm बीच स्ट्रिङ पठाउँदा हरेकपटक लिनियर मेमोरीमा UTF-8 / UTF-16 रूपान्तरण र मेमोरी कपी गर्नुपर्छ।
- **एसिङ्क्रोनस I/O अनुकूलन**: एज लजिकमा `fetch` र नेटवर्क कनेक्सनको ठूलो निर्भरता हुन्छ। परम्परागत सिन्क्रोनस Wasm ले JS `Promise` लाई सिधै प्रतीक्षा गर्न सक्दैन, र Asyncify इंस्ट्रुमेन्टेसन प्रयोग गर्दा आउटपुटको आकार फेरि बढ्छ।

MoonBit र तीनवटा WebAssembly सुविधाहरूले यी तीनै प्रकारका समस्या एकसाथ समाधान गर्छन्:

- **WasmGC**: अब्जेक्ट लेआउट र गार्बेज कलेक्सन सिधै होस्ट V8 इन्जिनले सम्हाल्छ, त्यसैले `.wasm` मा रनटाइम प्याकेज गर्नुपर्दैन।
- **JS String Builtins**: `wasm:js-string` र `wasm:js/string-constants` मार्फत MoonBit को `String` लाई सिधै V8 का JS स्ट्रिङ अब्जेक्टसँग मिलाइन्छ, जसले पारामिटर पठाउँदा र फिर्ता गर्दा जिरो-कपी सम्भव बनाउँछ।
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` र `WebAssembly.promising` मार्फत V8 ले Wasm कल स्ट्याकलाई सस्पेन्ड र रिज्युम गर्छ, जसबाट MoonBit ले सामान्य सिन्क्रोनस लेखनशैलीमै होस्टका एसिङ्क्रोनस API कल गर्न सक्छ।

पहिले `workerd` ले स्थिर `.wasm` मोड्युल लोड गर्दा JS String Builtins का लागि आवश्यक कम्पाइलेसन विकल्पहरू पास गर्दैनथ्यो, जसका कारण `wasm:js-string` भएका मोड्युलहरू इन्स्ट्यान्सिएट हुन असफल हुन्थे। नयाँ संस्करणको `workerd` (यस लेखमा परीक्षण गरिएको संस्करण `workerd@1.20261216.1` / V8 `16.0.141.12`) ले `wasm_esm_integration_builtins` कम्प्याटिबिलिटी फ्ल्याग थपेको छ र साथै JSPI पनि नेटिभ रूपमा उपलब्ध गराएको छ, जसले यो सम्पूर्ण समाधानलाई स्थानीय र अनलाइन दुवै वातावरणमा पूर्ण रूपमा चलाउन सक्षम बनाउँछ।

## दुई、उद्देश्य

1. सिधै छुट्याएर पुनःप्रयोग गर्न सकिने MoonBit `wasm-gc` + `workerd` को न्यूनतम प्रोजेक्ट टेम्प्लेट उपलब्ध गराउनु।
2. `JS String Builtins` ले ASCII, चिनियाँ अक्षर र Emoji सुरोगेट जोडहरूमा जिरो-कपी अन्तरसञ्चार गर्छ भन्ने प्रमाणित गर्नु।
3. JSPI मार्फत एसिङ्क्रोनस `fetch` र `cloudflare:sockets` का आउटबाउन्ड TCP कनेक्सन जोडिएको छ भन्ने प्रमाणित गर्नु।
4. `moon-wasm-opt` का आकार-कमी प्यारामिटर, स्थानीय स्वचालित परीक्षण र Cloudflare API पब्लिसिङ स्क्रिप्ट उपलब्ध गराएर भावी PostgreSQL / Redis कनेक्सन लाइब्रेरीहरू प्याकेज गर्ने कामका लागि आधार तयार पार्नु।

## तीन、संरचना र टूलचेन

### कल सम्बन्ध

```mermaid
flowchart TD
    Client["HTTP क्लाइन्ट (curl / ब्राउजर)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP राउटिङ"]
        WasmJS["src/worker/wasm.js — JSPI प्याकेजिङ (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM सर्भिस बाइन्डिङ"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"एक्सपोर्ट गरिएको फङ्सन कल"| WasmJS
        WasmJS <-->|"जिरो-कपी String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI सस्पेन्ड/रिज्युम)"| Upstream
        Wasm -.->|"env.tcp (JSPI सस्पेन्ड/रिज्युम)"| TcpJS
    end

    TcpJS -->|"connect() आउटबाउन्ड TCP"| TcpSrv["TCP सर्भिस (127.0.0.1:19999 / सार्वजनिक नेटवर्क)"]
```

`index.js` ले अनुरोधहरू प्राप्त गरी राउटिङ वितरण गर्छ, `wasm.js` ले `.wasm` इन्स्ट्यान्सिएट गरी JSPI मार्फत एसिङ्क्रोनस क्षमताहरू जोड्छ, र स्ट्रिङ प्रशोधन तथा परिणाम संयोजन `_build/mooncf.wasm` मा हुन्छ।

### डाइरेक्टरी सूची

**MoonBit सोर्स कोड (`src/`)**

- `src/moon.pkg`: रूट प्याकेज कन्फिगरेसन, `foreign_library` प्रकार र `wasm-gc` लिङ्किङ विकल्पहरू घोषणा गर्छ
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` एक्सपोर्ट गर्छ
- `src/text/`: `text.mbt` र `moon.pkg`, स्ट्रिङ कन्क्याटिनेसन र Unicode विश्लेषण
- `src/fetch/`: `fetch.mbt` र `moon.pkg`, `env.fetch` इम्पोर्ट गरी प्रतिक्रियाको सारांश फिर्ता गर्छ
- `src/tcp/`: `tcp.mbt` र `moon.pkg`, `env.tcp` आयात गरी TCP प्रतिक्रियाको सारांश फिर्ता गर्छ

**Worker होस्ट तह (`src/worker/`)**

- `src/worker/index.js`: `workerd` इन्ट्री पोइन्ट र HTTP राउटिङ
- `src/worker/wasm.js`: wasm इन्स्ट्यान्स गरी JSPI मार्फत `fetch` / `tcp` रैप गर्छ
- `src/worker/tcp.js`: `cloudflare:sockets` को `connect()` पढाइ-लेखाइ कार्यान्वयन
- `src/worker/upstream.js`: `scheduler.wait()` ढिलाइसहितको अपस्ट्रिम Worker

**कन्फिगरेसन र स्क्रिप्टहरू (रुट डाइरेक्टरी र `lib/`)**

- `workerd.capnp`: स्थानीय स्वतन्त्र `workerd` कन्फिगरेसन
- `moon.mod`, `package.json`: MoonBit मोड्युल र Bun निर्भरता सूची
- `build.js` / `lib/build.js`: MoonBit कम्पाइल, `moon-wasm-opt` ले कम्प्रेस र Brotli आकारको तथ्याङ्क सङ्कलन
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: स्ट्याटिक imports जाँच र `workerd` इन्टिग्रेसन परीक्षण
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: स्थानीय `workerd` र TCP echo सेवा सुरु गर्ने
- `dist.js` / `lib/cloudflare.js`: Cloudflare API मार्फत Worker अपलोड गरी अनलाइन सत्यापन गर्ने

### उपकरण-शृङ्खला संस्करणहरू

| उपकरण | संस्करण |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## चार, चरण-दर-चरण प्रयोग गरौँ

### चरण 1: पहिले चलाऔँ

निर्भरताहरू इन्स्टल गरेपछि `./test.js` चलाएर स्थानीय MoonBit, Bun र `workerd` सबैले सामान्य रूपमा सहकार्य गर्न सक्छन् भन्ने पुष्टि गर्नुहोस्:

```sh
bun install
./test.js
```

परीक्षण सफल भएपछि निम्न आउटपुट देखिन्छ:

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

विभिन्न राउटमा म्यानुअल अनुरोध गर्न `./dev.js` चलाएर स्थानीय सेवा सुरु गर्न सकिन्छ। यो स्क्रिप्टले `127.0.0.1:8787` (HTTP) र `127.0.0.1:19999` (TCP echo) दुवैमा लिसन गर्छ:

```sh
./dev.js
```

त्यसपछि `curl` प्रयोग गरी इन्टरफेस सत्यापन गर्न सकिन्छ:

```sh
# रनटाइम, एक्सपोर्ट गरिएका फङ्सन र JSPI समर्थनको अवस्था
curl http://127.0.0.1:8787/

# चिनियाँ प्यारामिटर पठाएर अभिवादन स्ट्रिङ फिर्ता गर्छ
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, चिनियाँ र Emoji मिसिएको स्ट्रिङ विश्लेषण
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST मार्फत बहु-पङ्क्ति टेक्स्टको आउट-अन्ड-ब्याक
curl -X POST --data-binary 'line1
नमस्ते 👋' http://127.0.0.1:8787/echo

# JSPI मार्फत अपस्ट्रिम ढिलाइ भएको इन्टरफेसमा एसिन्क्रोनस अनुरोध
curl 'http://127.0.0.1:8787/fetch'

# JSPI र connect() मार्फत स्थानीय 19999 पोर्टको TCP echo सेवामा अनुरोध
curl 'http://127.0.0.1:8787/tcp'

# TCP मार्फत example.com:80 लाई कच्चा HTTP/1.0 अनुरोध पठाउने
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

रिपोजिटरीको कोड <https://mooncf-app.5kk.workers.dev/> मा पनि डिप्लोय गरिएको छ। माथिका कमान्डहरूमा `http://127.0.0.1:8787` लाई अनलाइन ठेगानाले प्रतिस्थापन गरेपछि सिधै पहुँच गर्न सकिन्छ (अनलाइन TCP को सीमाहरूका लागि चरण 4 हेर्नुहोस्)।

### चरण 2: स्ट्रिङ जीरो-कपी (JS String Builtins)

JS String Builtins नभएको अवस्थामा JS र Wasm बीच स्ट्रिङ आदानप्रदान गर्दा लिनियर मेमोरीमा एन्कोडिङ-डिकोडिङ र प्रतिलिपि बनाउनुपर्छ। यो सुविधा सक्रिय गरेपछि MoonBit को `String` सिधै V8 को नेटिभ JS स्ट्रिङ रेफरेन्ससँग मेल खान्छ, फङ्सन प्यारामिटर पठाउने, फिर्ता गर्ने र स्ट्रिङ जोड्ने क्रममा लिनियर मेमोरीको प्रतिलिपि बनाउनुपर्ने काम हटाउँछ।

रुट प्याकेज कन्फिगरेसन फाइल `src/moon.pkg` निम्नानुसार छ:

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

`foreign_library` ले रुट प्याकेज होस्टले कल गर्न सक्ने लाइब्रेरी मोड्युलका रूपमा कम्पाइल गरिन्छ भन्ने जनाउँछ। उपप्याकेज `src/text/moon.pkg`, `src/fetch/moon.pkg` र `src/tcp/moon.pkg` लाई `pkgtype(kind: "library")` का रूपमा घोषणा गरी समान `wasm-gc` लिङ्क विकल्पहरू कन्फिगर गरिएका छन्।

`src/app.mbt` ले `#export_name(...)` प्रयोग गरी इन्ट्री फङ्सन एक्सपोर्ट गर्छ, र `src/text/text.mbt` ले सीधै मानक स्ट्रिङ मेथडहरू प्रयोग गर्छ:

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

`"Hello 世界 👋"` पठाउँदा `/analyze` ले `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` फिर्ता गर्छ। Emoji `👋` ले 2 वटा UTF-16 कोड युनिट ओगट्ने भएकाले `length()` `11` हुन्छ, Unicode कोड पोइन्टअनुसार गनिएको `char_length()` `10` हुन्छ, र `rev()` ले पनि प्रोक्सी जोडीलाई बिगार्दैन।

होस्ट पट्टि `workerd.capnp` मा अनुकूलता फ्ल्याग अनिवार्य रूपमा खोल्नुपर्छ:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

यो फ्ल्याग नभए `workerd` ले `wasm:js-string` लाई सामान्य import का रूपमा खोज्ने र इन्स्ट्यान्सेसन असफल हुनेछ।

`lib/wasm.js` प्रयोग गरी `_build/mooncf.wasm` विश्लेषण गर्दा सबै स्ट्याटिक imports देख्न सकिन्छ:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 वटा स्ट्रिङ कन्स्ट्यान्ट global
```

तर `workerd` रनटाइममा `GET /` एक्सेस गर्दा `WebAssembly.Module.imports()` ले `env` मात्र फिर्ता गर्छ, किनकि builtins र स्ट्रिङ कन्स्ट्यान्टहरू embedder ले सिधै उपलब्ध गराइसकेको हुन्छ।

### चरण 3: एसिन्क्रोनस `fetch` (JSPI)

`moonbitlang/core/async` मा हाल `wasm-gc` इभेन्ट लूप कार्यान्वयन छैन, त्यसैले सिधै `@async.sleep` कल गर्दा `sleep() is unimplemented on WASM backend` त्रुटि आउँछ। यस परियोजनाले एसिन्क्रोनस I/O जोड्न JSPI प्रयोग गर्छ: MoonBit पट्टि सिङ्क्रोनस फङ्सन लेखाइ कायम रहन्छ, र प्रतीक्षा अवधिमा V8 ले Wasm कल स्ट्याकलाई निलम्बन गरी पुनःसञ्चालन गर्छ।

पहिले `src/fetch/fetch.mbt` मा synchronous signature अनुसार host import function `env.fetch` घोषणा गर्नुहोस्:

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

त्यसपछि `src/worker/wasm.js` मा दुवै तर्फ JSPI wrapping तयार गर्नुहोस्: async imports लाई `WebAssembly.Suspending` ले wrap गर्नुहोस्, async entry points लाई `WebAssembly.promising` ले export गरेर `Promise` return गर्ने function बनाउनुहोस्:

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

suspend र resume प्रक्रिया validate गर्न, `src/worker/upstream.js` ले `await scheduler.wait(ms)` प्रयोग गरेर वास्तविक async delay बनाउँछ:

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

`/fetch?path=/delay?ms=300&text=...` request गर्दा, V8 ले `fetchSummary` मार्फत Wasm मा प्रवेश गर्छ, `host_fetch` call गर्दा `Suspending` import लागू भएर वर्तमान stack frame suspend हुन्छ; `upstream.js` को response फर्केपछि, V8 ले stack frame resume गरेर `summarize` जारी राख्छ र अन्ततः `Promise` resolve हुन्छ।

### चरण ४: native TCP (`cloudflare:sockets`)

Outbound TCP ले समान JSPI mechanism reuse गर्छ। `src/tcp/tcp.mbt` ले `host_tcp` import घोषणा गर्छ र पहिलो ६४ characters truncate गरेर summary return गर्छ:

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

`src/worker/tcp.js` ले Cloudflare Workers को `connect()` call गरेर connection सिर्जना गर्छ र stream data read/write गर्छ, single read को limit `MAX_BYTES = 65536` छ, र अन्त्यमा `finally` मा socket बन्द गर्छ:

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

`src/worker/wasm.js` ले `tcpExchange` को `try/catch` थपेको छ; connection exception भए MoonBit मा `"TCP_ERROR: <त्रुटि सन्देश>"` return हुन्छ।

स्थानीय execution को लागि `workerd` लाई local loopback र network access दिनुपर्छ। `workerd.capnp` मा `internet` service settings गरिएको छ:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

साथै `lib/tcp-server.js` ले `127.0.0.1:19999` मा listen गर्छ, data पाएपछि `"echo:" + payload` write back गर्छ र connection बन्द गर्छ। स्थानीय standalone `workerd` मा `/tcp` test सबै pass हुन्छन्; वर्तमान test account ले Cloudflare production मा `connect()` call गर्दा `TCP_ERROR: proxy request failed` फर्कन्छ, त्यसैले `./dist.js` ले default मा online TCP validation skip गर्छ, `CF_TEST_TCP=1 ./dist.js` ले force run गर्न सकिन्छ।

### चरण ५: size optimization (`moon-wasm-opt`)

`lib/build.js` ले `release` build पछि MoonBit toolchain मा built-in `moon-wasm-opt` (Binaryen 125) call गरेर secondary optimization गर्छ:

| चरण | आकार |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (२.२ KB कम, ३५.९% कमी) |
| Brotli compression पछि | `1.8 KB` |

प्रयोग गरिएको command:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parameters को effect तीन समूहमा विभाजन:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, reference types र multi-value return support सक्षम गर्छ।
- `-O4 --converge`: highest level optimization र size स्थिर हुन्जोजसम्म iterate गर्छ।
- `--strip-debug --strip-producers --strip-target-features`: debug info र non-runtime metadata segments हटाउँछ।

दुई प्रकारका pass सक्षम गर्न सकिँदैन: `--gto` / `--remove-unused-types` / `--type-merging` मा `--closed-world` assumption आवश्यक छ, जुन host `imports` सहितका library modules लाई तोड्छ; `--minify-imports` ले import names rewrite गर्छ, `workerd` का module र builtin binding conventions तोड्छ।

### चरण ६: routing, testing र publishing

#### HTTP routing

| Method | Path | विवरण |
| --- | --- | --- |
| `GET` | `/` | runtime, wasm exports र JSPI support जानकारी |
| `GET` | `/hello?name=World` | string लाई MoonBit मा greeting concatenation गर्न pass गरिन्छ र फर्कन्छ |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 length, code point count, पहिलो character, पहिलो ३ characters, reversed result |
| `POST` | `/echo` | request body string round-trip (POST बाहेक `405` return हुन्छ) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit ले JSPI मार्फत upstream `UPSTREAM.fetch` call गर्छ |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit ले JSPI मार्फत `cloudflare:sockets` call गर्छ |
| Other | Other paths | `404` `{ error: "not_found" }` return हुन्छ |

#### Automated testing र publishing

`./test.js` ले तीन चरणको validation क्रमशः पूरा गर्छ: build गरेर size reduction verify गर्छ, `wasm:js-string` का ५ items exports र `wasm:js/string-constants` का constants को static check गर्छ, `workerd` र local TCP echo service start गरेर `lib/cases.js` का सबै HTTP/JSPI/TCP test cases run गर्छ।

Production deployment `./dist.js` र `lib/cloudflare.js` ले Cloudflare Workers REST API v4 direct call गरेर गर्छन्, `wrangler` install गर्न आवश्यक छैन। Deployment अगाडि `~/.config/token/cf.js` (वा `CF_CONFIG` बाट path specify गरेर) मा `CF_ID` र `CF_TOKEN` export गर्नुहोस्:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers सम्पादन अनुमति भएको API Token";
```

`./dist.js` चलाएपछि, स्क्रिप्टले `.wasm` लाई पुनः कम्पाइल गरी अनुकूलन गर्दछ, `mooncf-upstream` र `mooncf-app` अपलोड गरी `UPSTREAM` सँग बाँध्दछ, दुवैका `workers.dev` सबडोमेन सक्रिय गर्दछ, अनि अनलाइन ठेगानामा `onlineCases` सत्यापन चलाउँदछ।

#### सामान्यतः प्रयोग हुने कमाण्डहरू

| कमाण्ड | विवरण |
| --- | --- |
| `bun install` | निर्भरताहरू स्थापना (workerd सहित) |
| `./build.js` | निर्माण, अनुकूलन तथा `.wasm` र Brotli को आकार निष्कासन |
| `./test.js` | निर्माण, स्थिर imports र स्थानीय एकीकृत परीक्षण चलाउन |
| `./dev.js` | स्थानीय `workerd` (`127.0.0.1:8787`) र TCP echo सेवा (`127.0.0.1:19999`) सुरु गर्न |
| `./dist.js` | Cloudflare मा प्रकाशित गरी अनलाइन सत्यापन चलाउन |
| `CF_TEST_TCP=1 ./dist.js` | प्रकाशित गरी अनलाइन TCP सत्यापन बाध्यतापूर्वक चलाउन |

## पाँच, अर्को चरणको योजना

हालको परियोजनाले `wasm-gc`, JS String Builtins, JSPI र `cloudflare:sockets` को सहकार्य विधि सफलतापूर्वक प्रमाणित गरिसकेको छ। यसको आधारमा अब यस क्षमतालाई स्वतन्त्र PostgreSQL र Redis क्लाइएन्ट लाइब्रेरीसम्म विस्तार गर्ने योजना छ:

1. **बाइटस्ट्रिम संचार तह (`mooncf/socket`)**: हालको एकल टेक्स्ट अनुरोधलाई दीर्घकालीन कनेक्सनमा आधारित बाइनरी बाइटस्ट्रिम (`Bytes` / `Uint8Array`) पढाइ-लेखाइ ब्रिजमा रूपान्तरण गर्ने, जसले `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` अपग्रेड र टाइमआउट व्यवस्थापनलाई समर्थन गर्दछ।
2. **Redis क्लाइएन्ट (`mooncf/redis`)**: शुद्ध MoonBit प्रयोग गरी RESP2 / RESP3 स्ट्रिमिङ पार्सिङ र एन्कोडिङ कार्यान्वयन गर्ने, साथै `AUTH` / `HELLO`, सामान्यतः प्रयोग हुने KV/Hash/List/ZSet कमाण्डहरू, Pipeline र `MULTI` / `EXEC` लाई समर्थन गर्ने।
3. **PostgreSQL क्लाइएन्ट (`mooncf/pg`)**: शुद्ध MoonBit प्रयोग गरी Wire Protocol v3 कार्यान्वयन गर्ने, जसमा `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 प्रमाणीकरण, Simple/Extended Query प्यारामिटराइज्ड क्वेरी, ट्रान्जेक्सन र सामान्यतः प्रयोग हुने प्रकारहरूको डिकोडिङ समावेश छ।

## छ, सन्दर्भ सामग्री

- [MoonBit आधिकारिक ब्लग: JS String Builtins समर्थन विवरण](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit आधिकारिक दस्तावेज](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC प्रस्ताव रिपोजिटरी](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins प्रस्ताव](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) प्रस्ताव](https://github.com/WebAssembly/js-promise-integration)
- [V8 आधिकारिक ब्लग: WebAssembly JSPI API को परिचय](https://v8.dev/blog/jspi)
- [Cloudflare workerd ओपन-सोर्स रिपोजिटरी](https://github.com/cloudflare/workerd)
- [Cloudflare Workers दस्तावेज: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers दस्तावेज: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf अनलाइन प्रदर्शन ठेगाना](https://mooncf-app.5kk.workers.dev/)
