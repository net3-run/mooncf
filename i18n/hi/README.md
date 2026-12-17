# mooncf

MoonBit `wasm-gc` और स्टैंडअलोन `workerd` का न्यूनतम प्रैक्टिकल प्रोजेक्ट। वर्तमान में HTTP राउटिंग, JS String Builtins ज़ीरो-कॉपी स्ट्रिंग्स, JSPI असिंक `fetch` और `cloudflare:sockets` TCP कनेक्शन सफलतापूर्वक चालू हैं; оптимीज़ेशन के बाद `.wasm` साइज़ 4.0 KB है (Brotli कंप्रेस करने पर 1.8 KB)।

इस बेसलाइन के आधार पर, प्रोजेक्ट का अगला चरण Cloudflare `connect()` पर आधारित MoonBit `wasm-gc` के लिए PostgreSQL (Wire Protocol v3) और Redis (RESP2 / RESP3) नेटिव कनेक्शन लाइब्रेरी विकसित करना है।

## एक. पृष्ठभूमि

Cloudflare Workers और इसका ओपन-सोर्स रनटाइम `workerd` V8 Isolates पर चलते हैं, जहाँ स्क्रिप्ट पैकेज साइज़ और कोल्ड-स्टार्ट देरी पर सख्त सीमाएँ होती हैं। ऐसे माहौल में नॉन-JavaScript भाषाओं को शामिल करने में पहले मुख्य रूप से तीन बाधाएँ आती थीं:

- **रनटाइम साइज़**: गार्बेज-कलेक्शन वाली भाषाएँ (जैसे Go) आमतौर पर रनटाइम और GC दोनों को `.wasm` में शामिल करती हैं, जिससे साइज़ अक्सर कई MB तक पहुँच जाता है; Rust का साइज़ छोटा होता है, लेकिन बिज़नेस लॉजिक में ओनरशिप और `wasm-bindgen` ग्लू को संभालना ज़रूरी होता है।
- **स्ट्रिंग एन्कोडिंग/डिकोडिंग ओवरहेड** : पारंपरिक Wasm में नेटिव स्ट्रिंग टाइप नहीं होती, इसलिए हर बार JS और Wasm के बीच स्ट्रिंग पास करने पर लिनियर मेमोरी में UTF-8 / UTF-16 कन्वर्ज़न और मेमोरी कॉपी करनी पड़ती है।
- **एसिंक I/O एडैप्टेशन** : एज्ड लॉजिक ज़्यादातर `fetch` और नेटवर्क कनेक्शन पर निर्भर करता है; पारंपरिक सिंक Wasm JS `Promise` का सीधे इंतज़ार नहीं कर सकता, और Asyncify इंस्ट्रूमेंटेशन अपनाने से आर्टिफैक्ट साइज़ और बढ़ जाता है।

MoonBit और तीन WebAssembly फीचर मिलकर इन तीनों समस्याओं का एक साथ समाधान करते हैं:

- **WasmGC** : ऑब्जेक्ट लेआउट और गार्बज-कॉलेक्शन सीधे होस्ट V8 इंजन को सौंपे जाते हैं, इसलिए `.wasm` में रनटाइम पैक करने की ज़रूरत नहीं रहती।
- **JS String Builtins** : `wasm:js-string` और `wasm:js/string-constants` के ज़रिए MoonBit `String` सीधे V8 में JS स्ट्रिंग ऑब्जेक्ट से मैप होता है, जिससे ज़ीरो-कॉपी पैरामीटर ट्रांसफर और रिटर्न संभव होता है।
- **JSPI (JavaScript Promise Integration)** : `WebAssembly.Suspending` और `WebAssembly.promising` के ज़रिए V8 Wasm कॉल स्टैक को सस्पेंड और रिज़्यूम करता है, जिससे MoonBit सामान्य सिंक्रोनस सेंटैक्स में होस्ट के असिंक API कॉल कर सकता है।

प्राचीन संस्करण के `workerd` में स्टैटिक `.wasm` मॉड्यूल लोड करते समय JS String Builtins के लिए ज़रूरी कंपाइल ऑप्शन पास नहीं होते थे, जिससे `wasm:js-string` वाले मॉड्यूल का इंस्टेंसियेशन फेल होता था। नया `workerd` (इस लेख में सत्यापित संस्करण `workerd@1.20261216.1` / V8 `16.0.141.12`) में `wasm_esm_integration_builtins` कम्पाटिबिलिटी फ्लैग जोड़ा गया है, साथ ही JSPI नेटिव रूप से उपलब्ध है, जिससे यह समूह लोकल और प्रोड्यूसन दोनों पर पूरी तरह चलेगा।

## दो. उद्देश्य

1. एक MoonBit `wasm-gc` + `workerd` न्यूनतम प्रोजेक्ट टेम्पलेट प्रदान करना जो सीधे बटोरकर पुनः उपयोग किया जा सके।
2. `JS String Builtins` की ASCII, चीनी और Emoji सूरोगेट पेयर पर ज़ीरो-कॉपी इंटरऑपरेशन की सत्यापित।
3. JSPI के ज़रिए असिंक `fetch` और `cloudflare:sockets` आउटबाउंड TCP कनेक्शन की ब्रिजिंग की सत्यापित।
4. `moon-wasm-opt` साइज़ रिडक्शन पैरामीटर, लोकल ऑटोमेटेड टेस्टिंग और Cloudflare API डीप्लॉयमेंट स्क्रिप्ट प्रदान करें, ताकि आगे PostgreSQL / Redis कनेक्शन लाइब्रेरी एंक्apsulation का आधार बने।

## तीन. संरचना और टूलचेन

### कॉल रिलेशनशिप

```mermaid
flowchart TD
    Client["HTTP Client (curl / ब्राउज़र)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP राउटिंग"]
        WasmJS["src/worker/wasm.js — JSPI व्रैपिंग (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"एक्सपोर्टेड फ़ंक्शन कॉल"| WasmJS
        WasmJS <-->|"ज़ीरो-कॉ
        Wasm -.->|"env.fetch (JSPI सस्पेंड/रिज़्यूम)"| Upstream
        Wasm -.->|"env.tcp (JSPI सस्पेंड/रिज़्यूम)"| TcpJS
    end

    TcpJS -->|"connect() आउटबॉउंड TCP"| TcpSrv["TCP सर्विस (127.0.0.1:19999 / पब्लिक नेटवर्क)"]
```

`index.js` रिक्वेस्ट प्राप्त करने और रूटिंग डिस्ट्रिब्यूट करने के लिए ज़िम्मेदार है, `wasm.js` `.wasm` इंस्टेंशिएट करने और JSPI के ज़रिए असिंक्रोनस क्षमताओं को ब्रिज करने के लिए ज़िम्मेदार है, और स्ट्रिंग प्रोसेसिंग तथा रिजल्ट असेंबली `_build/mooncf.wasm` में चलती है।

### डायरेक्टरी सूची

**MoonBit सोर्स कोड (`src/`)**

- `src/moon.pkg`: रूट पैकेज कॉन्फ़िगरेशन, जो `foreign_library` टाइप और `wasm-gc` लिंकिंग ऑप्शन डिक्लेयर करता है
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` एक्सपोर्ट करता है
- `src/text/`: `text.mbt` और `moon.pkg`, स्ट्रिंग कॉन्कैटिनेशन और Unicode एनालिसिस
- `src/fetch/`: `fetch.mbt` और `moon.pkg`, `env.fetch` इम्पोर्ट करके रिस्पॉन्स समरी लौटाता है
- `src/tcp/`: `tcp.mbt` और `moon.pkg`, `env.tcp` इम्पोर्ट करें और TCP रिस्पॉन्स सारांश लौटाएँ

**वर्कर होस्ट लेयर (`src/worker/`)**

- `src/worker/index.js`: `workerd` एंट्री पॉइंट और HTTP रूटिंग
- `src/worker/wasm.js`: wasm को इंस्टेंशिएट करें, और JSPI से `fetch` / `tcp` को व्रैप करें
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` का रीड-राइट कार्यान्वयन
- `src/worker/upstream.js`: `scheduler.wait()` डिले के साथ अपस्ट्रीम वर्कर

**कॉन्फ़िगरेशन और स्क्रिप्ट (रूट डायरेक्टरी और `lib/`)**

- `workerd.capnp`: स्थानीय स्वतंत्र `workerd` कॉन्फ़िगरेशन
- `moon.mod`, `package.json`: MoonBit मॉड्यूल और Bun डिपेंडेंसी सूची
- `build.js` / `lib/build.js`: MoonBit कंपाइल करें, `moon-wasm-opt` कंप्रेशन और Brotli साइज़ सांख्यिकी
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: स्टैटिक imports जाँच और `workerd` इंटीग्रेशन टेस्ट
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: स्थानीय `workerd` और TCP echo सर्विस शुरू करें
- `dist.js` / `lib/cloudflare.js`: Cloudflare API के माध्यम से Worker अपलोड करें और ऑनलाइन सत्यापन करें

### टूलचेन संस्करण

| टूल | संस्करण |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## चार, चरण-दर-चरण कार्यान्वयन

### चरण 1: पहले इसे चलाएँ

डिपेंडेंसी इंस्टॉल करने के बाद `./test.js` चलाएँ, यह सुनिश्चित करें कि स्थानीय MoonBit, Bun और `workerd` सभी सामान्य रूप से सहयोग कर सकते हैं:

```sh
bun install
./test.js
```

टेस्ट पास होने पर आउटपुट इस प्रकार होगा:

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

यदि आपको प्रत्येक रूट को मैन्युअल रूप से अनुरोध करने की आवश्यकता है, तो स्थानीय सर्विस शुरू करने के लिए `./dev.js` चलाएँ। यह स्क्रिप्ट एक साथ `127.0.0.1:8787` (HTTP) और `127.0.0.1:19999` (TCP echo) पर लिसन करेगी:

```sh
./dev.js
```

इसके बाद आप `curl` का उपयोग करके इंटरफ़ेस को सत्यापित कर सकते हैं:

```sh
# रनटाइम, एक्सपोर्टेड फ़ंक्शन और JSPI समर्थन की स्थिति
curl http://127.0.0.1:8787/

# चीनी पैरामीटर पास करें, ग्रीटिंग स्ट्रिंग लौटाएँ
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, चीनी और Emoji के मिश्रित स्ट्रिंग का विश्लेषण
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST मल्टीलाइन टेक्स्ट का राउंड-ट्रिप
curl -X POST --data-binary 'line1
नमस्ते 👋' http://127.0.0.1:8787/echo

# JSPI के माध्यम से अपस्ट्रीम डिले इंटरफ़ेस का एसिंक्रोनस अनुरोध
curl 'http://127.0.0.1:8787/fetch'

# JSPI और connect() के माध्यम से स्थानीय 19999 पोर्ट TCP echo सर्विस का अनुरोध
curl 'http://127.0.0.1:8787/tcp'

# TCP के माध्यम से example.com:80 पर मूल HTTP/1.0 अनुरोध भेजें
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

रिपॉजिटरी का कोड <https://mooncf-app.5kk.workers.dev/> पर भी डिप्लॉय किया गया है। उपरोक्त कमांड में `http://127.0.0.1:8787` को ऑनलाइन पते से बदलकर सीधे एक्सेस किया जा सकता है (ऑनलाइन TCP की सीमाओं के लिए चरण 4 देखें)।

### चरण 2: स्ट्रिंग ज़ीरो-कॉपी (JS String Builtins)

JS String Builtins के बिना, JS और Wasm के बीच स्ट्रिंग्स का आदान-प्रदान करने के लिए लीनियर मेमोरी में एन्कोडिंग रूपांतरण और कॉपी की आवश्यकता होती है। इस सुविधा को सक्षम करने के बाद, MoonBit का `String` सीधे V8 के नेटिव JS स्ट्रिंग रेफ़रेंस से मेल खाता है, और फ़ंक्शन पैरामीटर पासिंग, रिटर्न और स्ट्रिंग कॉन्कैटिनेशन के लिए अब लीनियर मेमोरी को कॉपी करने की आवश्यकता नहीं होती।

रूट पैकेज कॉन्फ़िगरेशन फ़ाइल `src/moon.pkg` इस प्रकार है:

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

`foreign_library` इंगित करता है कि रूट पैकेज को होस्ट द्वारा कॉल किए जाने वाले लाइब्रेरी मॉड्यूल के रूप में कंपाइल किया जाता है। सबपैकेज `src/text/moon.pkg`, `src/fetch/moon.pkg` और `src/tcp/moon.pkg` को `pkgtype(kind: "library")` के रूप में घोषित किया गया है, और उनके लिए समान `wasm-gc` लिंकिंग विकल्प कॉन्फ़िगर किए गए हैं।

`src/app.mbt` एंट्री फ़ंक्शन को एक्सपोर्ट करने के लिए `#export_name(...)` का उपयोग करता है, और `src/text/text.mbt` सीधे मानक स्ट्रिंग मेथड का उपयोग करता है:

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

`"Hello 世界 👋"` पास करने पर, `/analyze` यह लौटाता है: `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`। Emoji `👋` 2 UTF-16 कोड यूनिट लेता है, इसलिए `length()` `11` है, और Unicode कोड पॉइंट के अनुसार गिने गए `char_length()` `10` हैं; `rev()` भी प्रॉक्सी जोड़ी को खराब नहीं करेगा।

होस्ट साइड को `workerd.capnp` में कम्पैटिबिलिटी फ़्लैग को सक्षम करना होगा:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

यदि यह फ़्लैग गायब है, तो `workerd` `wasm:js-string` को एक सामान्य इम्पोर्ट के रूप में खोजेगा, जिससे इंस्टेंशिएशन विफल हो जाएगा।

`_build/mooncf.wasm` को `lib/wasm.js` से पार्स करने पर सभी स्टैटिक इम्पोर्ट देखे जा सकते हैं:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 स्ट्रिंग कॉन्स्टेंट ग्लोबल
```

जबकि `workerd` रनटाइम पर `GET /` एक्सेस करने पर, `WebAssembly.Module.imports()` केवल `env` लौटाएगा, क्योंकि बिल्टिन्स और स्ट्रिंग कॉन्स्टेंट एम्बेडर द्वारा सीधे प्रदान किए जाते हैं।

### चरण 3: एसिंक्रोनस `fetch` (JSPI)

`moonbitlang/core/async` में वर्तमान में `wasm-gc` इवेंट लूप कार्यान्वयन नहीं है, इसलिए सीधे `@async.sleep` को कॉल करने पर `sleep() is unimplemented on WASM backend` त्रुटि मिलेगी। यह प्रोजेक्ट एसिंक्रोनस I/O को एक्सेस करने के लिए JSPI का उपयोग करता है: MoonBit साइड सिंक्रोनस फ़ंक्शन लेखन बनाए रखती है, और प्रतीक्षा के दौरान V8 Wasm कॉल स्टैक को सस्पेंड और रिस्टोर करता है।

पहले `src/fetch/fetch.mbt` में सिंक सिग्नेचर के अनुसार होस्ट इम्पोर्ट फ़ंक्शन `env.fetch` की घोषणा करें:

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

इसके बाद `src/worker/wasm.js` में दोनों ओर JSPI पैकेजिंग तैयार करें: एसिंक्रोनस इम्पोर्ट को `WebAssembly.Suspending` से लपेटें, एसिंक्रोनस एंट्री को `WebAssembly.promising` से `Promise` लौटाने वाले फ़ंक्शन के रूप में एक्सपोर्ट करें:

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

सस्पेंड और रिज़्यूम प्रक्रिया की पुष्टि करने के लिए, `src/worker/upstream.js` में `await scheduler.wait(ms)` का उपयोग करके वास्तविक एसिंक्रोनस विलंब बनाया जाता है:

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

`/fetch?path=/delay?ms=300&text=...` अनुरोध पर, V8 `fetchSummary` के माध्यम से Wasm में प्रवेश करता है, `host_fetch` कॉल करके `Suspending` इम्पोर्ट से टकराता है और वर्तमान स्टैक फ़्रेम को सस्पेंड कर देता है; जब `upstream.js` का रिस्पॉन्स लौटता है, V8 स्टैक फ़्रेम को रिज़्यूम करके `summarize` निष्पादित करना जारी रखता है और अंततः `Promise` को पूरा करता है।

### चरण 4: नेटिव TCP (`cloudflare:sockets`)

आउटबाउंड TCP उसी JSPI तंत्र का पुनः उपयोग करता है। `src/tcp/tcp.mbt` में `host_tcp` इम्पोर्ट घोषित किया जाता है और पहले 64 वर्णों को काटकर सारांश लौटाया जाता है:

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

`src/worker/tcp.js` Cloudflare Workers के `connect()` को कॉल करके कनेक्शन स्थापित करता है और स्ट्रीम डेटा को पढ़ता-लिखता है, एक बार में अधिकतम पढ़ने की सीमा `MAX_BYTES = 65536` है, समापन पर `finally` में सॉकेट बंद किया जाता है:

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

`src/worker/wasm.js` में `tcpExchange` के लिए `try/catch` जोड़ा गया है, कनेक्शन अपवाद पर MoonBit को `"TCP_ERROR: <त्रुटि संदेश>"` लौटाया जाता है।

स्थानीय चालू करने के लिए `workerd` को लोकल लूपबैक और नेटवर्क एक्सेस की अनुमति देनी होगी। `workerd.capnp` में `internet` सेवा कॉन्फ़िगर की गई है:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

संबद्ध `lib/tcp-server.js` `127.0.0.1:19999` पर लिसन करता है, डेटा प्राप्त होने पर `"echo:" + payload` वापस लिखता है और कनेक्शन बंद कर देता है। स्थानीय स्वतंत्र `workerd` में `/tcp` के सभी परीक्षण पास होते हैं; वर्तमान परीक्षण खाते पर Cloudflare प्रोडक्शन में `connect()` चलाए जाने पर `TCP_ERROR: proxy request failed` लौटता है, इसलिए `./dist.js` डिफ़ॉल्ट रूप से ऑनलाइन TCP सत्यापन छोड़ देता है, `CF_TEST_TCP=1 ./dist.js` से इसे ज़बरदस्ती चलाया जा सकता है।

### चरण 5: आकार अनुकूलन (`moon-wasm-opt`)

`lib/build.js` `release` संकलन के बाद MoonBit टूलचेन में शामिल `moon-wasm-opt` (Binaryen 125) को कॉल करके द्वितीयक अनुकूलन करता है:

| चरण | आकार |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB की कमी, 35.9% गिरावट) |
| Brotli संपीकरण के बाद | `1.8 KB` |

उपयोग की गई कमांड निम्नलिखित है:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

पैरामीटरों के कार्यों को तीन समूहों में विभाजित किया गया है:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, रेफरेंस टाइप और मल्टी-रिटर्न-वैल्यू समर्थन सक्षम करता है।
- `-O4 --converge`: उच्चतम स्तर का अनुकूलन और पुनरावृत्ति तब तक जब तक आकार में कोई बदलाव न हो।
- `--strip-debug --strip-producers --strip-target-features`: डीबगिंग जानकारी और गैर-रनटाइम मेटाडेटा सेक्शन हटाता है।

दो श्रेणी के पास सक्षम नहीं किए जा सकते: `--gto` / `--remove-unused-types` / `--type-merging` के लिए `--closed-world` परिकल्पना आवश्यक है, जो होस्ट `imports` वाले लाइब्रेरी मॉड्यूल को खराब कर देगी; `--minify-imports` इम्पोर्ट नामों को पुनर्लेखित कर देगा, जिससे `workerd` के मॉड्यूल और बिल्ट-इन बाइंडिंग कन्वेंशन बिगड़ जाए

### चरण 6: रूटिंग, परीक्षण और प्रकाशन

#### HTTP रूटिंग

| विधि | पथ | विवरण |
| --- | --- | --- |
| `GET` | `/` | रनटाइम, wasm exports और JSPI समर्थन की जानकारी |
| `GET` | `/hello?name=World` | स्ट्रिंग MoonBit में भेजकर greetings जोड़ने के बाद वापस लौटाया जाता है |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 लंबाई, कोड-पॉइंट संख्या, पहला कैरेक्टर, पहले 3 कैरेक्टर, उलटा परिणाम |
| `POST` | `/echo` | अनुरोध बॉडी स्ट्रिंग का round-trip (गैर-POST पर `405` लौटता है) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI के माध्यम से अपस्ट्रीम `UPSTREAM.fetch` को कॉल करता है |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI के माध्यम से `cloudflare:sockets` को कॉल करता है |
| अन्य | अन्य पथ | `404` `{ error: "not_found" }` लौटाता है |

#### स्वचालित परीक्षण और प्रकाशन

`./test.js` क्रमशः तीन सत्यापन चरण पूरे करता है: बिल्ड करके आकार में कमी की पुष्टि करना, `wasm:js-string` के 5 exports और `wasm:js/string-constants` के कॉन्स्टेंट्स का स्टैटिक सत्यापन करना, तथा `workerd` और स्थानीय TCP echo सेवा चलाकर `lib/cases.js` में सभी HTTP/JSPI/TCP टेस्ट केस चलाया जाता है।

प्रोडक्शन डिप्लॉयमेंट `./dist.js` और `lib/cloudflare.js` द्वारा Cloudflare Workers REST API v4 को सीधे कॉल करके पूरा होता है, `wrangler` इंस्टॉल करने की आवश्यकता नहीं है। डिप्लॉयमेंट से पहले `~/.config/token/cf.js` में (या `CF_CONFIG` के माध्यम से निर्दिष्ट पथ पर) `CF_ID` और `CF_TOKEN` एक्सपोर्ट करें:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers संपादन अनुमति वाला API टोकन";
```

`./dist.js` चलाने के बाद, स्क्रिप्ट `.wasm` को पुनः-कंपाइल और ऑप्टिमाइज़ करेगी, `mooncf-upstream` और `mooncf-app` को अपलोड करके `UPSTREAM` से बंधेगी, दोनों के लिए `workers.dev` उप-डोमेन सक्षम करेगी, और फिर ऑनलाइन पते पर `onlineCases` सत्यापन चलाएगी।

#### सामान्य कमांड

| कमांड | विवरण |
| --- | --- |
| `bun install` | डिपेंडेंसी इंस्टॉल करें (जिसमें `workerd` शामिल है) |
| `./build.js` | `.wasm` और Brotli आकार का निर्माण, ऑप्टिमाइज़ेशन व आउटपुट करें |
| `./test.js` | बिल्ड, स्टैटिक imports व स्थानीय एकीकरण परीक्षण चलाएँ |
| `./dev.js` | स्थानीय `workerd` (`127.0.0.1:8787`) व TCP echo सेवा (`127.0.0.1:19999`) शुरू करें |
| `./dist.js` | Cloudflare पर प्रकाशित करें व ऑनलाइन सत्यापन चलाएँ |
| `CF_TEST_TCP=1 ./dist.js` | प्रकाशित करें व ऑनलाइन TCP सत्यापन ज़बरदस्ती चलाएँ |

## पाँच, अगले कदम की योजना

वर्तमान प्रोजेक्ट ने `wasm-gc`, JS String Builtins, JSPI और `cloudflare:sockets` के सहयोग के तरीके को सत्यापित कर लिया है। आगे की योजना इस आधार पर क्षमताओं को स्वतंत्र PostgreSQL और Redis क्लाइंट लाइब्रेरी में विस्तारित करना है:

1. **बाइट-स्ट्रीम ट्रांसफ़र लेयर (`mooncf/socket`)**: वर्तमान एकल टेक्स्ट अनुरोध को लंबे कनेक्शन वाले बाइनरी बाइट-स्ट्रीम (`Bytes` / `Uint8Array`) रीड-राइट ब्रिज में बदलें, जो `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` अपग्रेड व टाइमआउट हैंडलिंग का समर्थन करता है।
2. **Redis क्लाइंट (`mooncf/redis`)**: शुद्ध MoonBit से RESP2 / RESP3 स्ट्रीमिंग पार्सिंग व एन्कोडिंग लागू करें, जो `AUTH` / `HELLO`, सामान्य KV/Hash/List/ZSet कमांड, Pipeline व `MULTI` / `EXEC` का समर्थन करता है।
3. **PostgreSQL क्लाइंट (`mooncf/pg`)**: शुद्ध MoonBit से Wire Protocol v3 लागू करें, जिसमें `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 प्रमाणीकरण, Simple/Extended Query पैरामीटराइज़्ड क्वेरी, ट्रांज़ैक्शन व सामान्य टाइप डिकोडिंग शामिल हैं।

## छह, संदर्भ सामग्री

- [MoonBit आधिकारिक ब्लॉग: JS String Builtins समर्थन विवरण](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit आधिकारिक दस्तावेज़](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC प्रस्ताव रिपॉज़िटरी](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins प्रस्ताव](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) प्रस्ताव](https://github.com/WebAssembly/js-promise-integration)
- [V8 आधिकारिक ब्लॉग: WebAssembly JSPI API का परिचय](https://v8.dev/blog/jspi)
- [Cloudflare workerd ओपन-सोर्स रिपॉजिटरी](https://github.com/cloudflare/workerd)
- [Cloudflare Workers दस्तावेज़: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers दस्तावेज़: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf ऑनलाइन डेमो पता](https://mooncf-app.5kk.workers.dev/)
