# mooncf

MoonBit `wasm-gc` आणि स्वतंत्र `workerd` च्या कमीत कमी प्राक्टिकल प्रकल्पाचा उलगडा. सध्या HTTP राउटिंग, JS String Builtins शून्य-कॉपी स्ट्रिंग्स, JSPI असिंक `fetch` आणि `cloudflare:sockets` TCP कनेक्शन हे सर्व चालू आहेत; ऑप्टिमाइझ केल्यावर `.wasm` चा आकार 4.0 KB (Brotli कॉम्प्रेशननंतर 1.8 KB).

या बेसलाइनवर आधारित, प्रकल्पाचा पुढचा टप्पा Cloudflare `connect()` वरून MoonBit `wasm-gc` ला PostgreSQL (Wire Protocol v3) आणि Redis (RESP2 / RESP3) नेटिव्ह कनेक्शन लायब्ररी wrap करून देण्याचा असेल.

## १. पार्श्वभूमी

Cloudflare Workers आणि त्यांचा ओपन-सोर्स रनटाइम `workerd` V8 Isolates वर चालतात, ज्यांना स्क्रिप्ट बंडल साइज आणि कूल-स्टार्ट लाटवर कडक मर्यादा लागू होतात. अशा वातावरणात JavaScript-पलीच्या भाषा आणणे, मागील काळात मुख्यतः तीन बाबींवर अडकून पडायचे:

- **रनटाइम आकार**: garbage collection असलेल्या भाषा (उदा. Go) साधारणपणे रनटाइम आणि GC दोन्ही `.wasm` मध्ये embed करतात, आकारने अनेक MB पोहोचतो; Rust चा आकार छोटा असला तरी बिझनेस लॉजिकमध्ये ownership आणि `wasm-bindgen` glue हाताळावा लागतो.
- **स्ट्रिंग कोडिंग-डेकोडिंग ओहोरा**: परंपरागत Wasm मध्ये नेटिव्ह स्ट्रिंग टाइप नसते, प्रत्येक वेळी JS आणि Wasm यांच्यामध्ये स्ट्रिंग हस्तांतरण करावे लागते तेव्हा रेषीय मेमरीमध्ये UTF-8 / UTF-16 रूपांतरण आणि मेमरी कॉपी करायला हवी.
- **असिंक I/O अनुकूलन**: edge लॉजिक मोठ्या प्रमाणावर `fetch` आणि नेटवर्क कनेक्शनवर अवलंबून असतो; परंपरागत सिंक Wasm ला JS `Promise` वाट पाहता येत नाही, तर Asyncify instrumentation वापरल्यास उत्पादनाचा आकार वाढतो.

MoonBit आणि तीन WebAssembly वैशिष्ट्यांनी हे तिन्ही प्रकारच्या समस्या एकाच वेळी सुटल्या:

- **WasmGC**: ऑब्जेक्ट लेआउट आणि garbage collection हे थेट होस्ट V8 इंजिनकडे सोपवले जातात, `.wasm` मध्ये रनटाइम embed करण्याची गरज उरत नाही.
- **JS String Builtins**: `wasm:js-string` आणि `wasm:js/string-constants` द्वारे, MoonBit `String` थेट V8 मधील JS स्ट्रिंग ऑब्जेक्टशी जुळतो, त्यामुळे शून्य-कॉपी पॅरामीटर पास आणि रिटर्न शक्य होते.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` आणि `WebAssembly.promising` द्वारे, V8 Wasm कॉल स्टॅक suspend आणि resume करतो, ज्यामुळे MoonBit साध्या सिंक्रोनस लेखनशैलीत होस्टच्या असिंक API वापरू शकतो.

आधीच्या `workerd` आवृत्त्यांमध्ये स्थिर `.wasm` मॉड्यूल लोड करताना JS String Builtins साठी आवश्यक कॉम्पायल पर्याय दिले जात नव्हते, त्यामुळे `wasm:js-string` असलेल्या मॉड्यूलचे instantiate अपयशी होता. नवीन `workerd` (या लेखात तपासलेली आवृत्ती `workerd@1.20261216.1` / V8 `16.0.141.12`) मध्ये `wasm_esm_integration_builtins` compat flag जोडली आहे, तसेच JSPI नेटिव्हपणे उपलब्ध आहे, त्यामुळे ही संयोजना स्थानिक आणि प्रोडक्शन दोन्ही ठिकाणी पूर्णपणे चालू शकते.

## २. उद्दिष्टे

1. थेट उलगडून पुन्हा वापरता येणारा MoonBit `wasm-gc` + `workerd` कमीत कमी प्रकल्प-नमुना देणे.
2. ASCII, चीनी आणि Emoji surrogate जोड्यांवर `JS String Builtins` च्या शून्य-कॉपी समवादाची सत्यापन करणे.
3. JSPI द्वारे असिंक `fetch` आणि `cloudflare:sockets` outbound TCP कनेक्शन ब्रिजिंगची सत्यापन करणे.
4. `moon-wasm-opt` साइज-ट्रिमिंग पॅरामीटर्स, स्थानिक automated testing आणि Cloudflare API deploy स्क्रिप्ट्स देणे, ज्यामुळे पुढील PostgreSQL / Redis कनेक्शन लायब्ररी wrap करण्यासाठी पाया तयार होईल.

## ३. रचना आणि टूलचेन

### कॉल संबंध

```mermaid
flowchart TD
    Client["HTTP Client (curl / ब्राउझर)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP राउटिंग"]
        WasmJS["src/worker/wasm.js — JSPI wrapper (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"exported फंक्शन कॉल"| WasmJS
        WasmJS <-->|"शून्य-कॉपी String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspend/resume)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspend/resume)"| TcpJS
    end

    TcpJS -->|"connect() outbound TCP"| TcpSrv["TCP सर्वर (127.0.0.1:19999 / पब्लिक)"]
```

`index.js` विनंती स्वीकारणे आणि राउट वितरण जबाबदार आहे, `wasm.js` `.wasm` instantiate करणे आणि JSPI द्वारे असिंक क्षमता ब्रिज करणे जबाबदार आहे; स्ट्रिंग प्रक्रिया आणि परिणाम रचना `_build/mooncf.wasm` मध्ये चालते.

### फोल्डर सूची

**MoonBit स्रोद कोड (`src/`)**

- `src/moon.pkg`: मूळ पॅकेज कॉन्फिगरेशन, `foreign_library` टाइप आणि `wasm-gc` लिंकिंग पर्याय घोषित करते
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` export करते
- `src/text/`: `text.mbt` आणि `moon.pkg`, स्ट्रिंग concat आणि Unicode विश्लेषण
- `src/fetch/`: `fetch.mbt` आणि `moon.pkg`, `env.fetch` import करून रिस्पॉन्स सारमुदा परतते
- `src/tcp/`: `tcp.mbt` आणि `moon.pkg`, `env.tcp` इम्पोर्ट करून TCP प्रतिसाद सारांश परत करते

**वर्कर होस्ट स्तर (`src/worker/`)**

- `src/worker/index.js`: `workerd` प्रवेश आणि HTTP राऊटिंग
- `src/worker/wasm.js`: wasm संस्थापन आणि JSPI सह `fetch` / `tcp` संवाढ
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` वाचन-लिहिती अमलबजावणी
- `src/worker/upstream.js`: `scheduler.wait()` विलंब असलेला अपस्ट्रीम वर्कर

**संरचना आणि स्क्रिप्ट्स (मूळ दिशा आणि `lib/`)**

- `workerd.capnp`: स्थानिक स्वतंत्र `workerd` संरचना
- `moon.mod`, `package.json`: MoonBit मॉड्यूल आणि Bun निर्भरता यादी
- `build.js` / `lib/build.js`: MoonBit संकलन, `moon-wasm-opt` संकोचन आणि Brotli आकार आकलन
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: स्थिर imports तपासणी आणि `workerd` एकत्रीकरण चाचणी
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: स्थानिक `workerd` आणि TCP echo सेवा सुरू करणे
- `dist.js` / `lib/cloudflare.js`: Cloudflare API द्वारे वर्कर अपलोड आणि ऑनलाइन सत्यापन

### टूलचेन आवृत्ती

| साधन | आवृत्ती |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## चार, पायरी-दर-पायरी हाताने करा

### पायरी 1: प्रथम चालू करा

निर्भरता स्थापित केल्यानंतर `./test.js` चालवा, स्थानिक MoonBit, Bun आणि `workerd` सर्व योग्यपणे एकत्र कार्यरत आहेत याचे निश्चित करा:

```sh
bun install
./test.js
```

चाचणी यशस्वी झाल्यावर खालीलप्रमाणे निकष होतो:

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

प्रत्येक राऊटकडे हस्त-प्रार्थना करण्यासाठी `./dev.js` चालवून स्थानिक सेवा सुरू करा. ही स्क्रिप्ट `127.0.0.1:8787` (HTTP) आणि `127.0.0.1:19999` (TCP echo) दोन्ही ऐकते:

```sh
./dev.js
```

नंतर `curl` द्वारे इंटरफेस तपासता येईल:

```sh
# रनटाईम, निर्यात केलेली फंक्शन आणि JSPI समर्थन स्थिती
curl http://127.0.0.1:8787/

# चीनी पॅरामीटर प्रविष्ट करून अभिवादन स्ट्रिंग परत करते
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, चीनी आणि Emoji मिश्रित स्ट्रिंग विश्लेषण
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST बहु-ओळी मजकूर परत
curl -X POST --data-binary 'line1
नमस्कार 👋' http://127.0.0.1:8787/echo

# JSPI द्वारे अपस्ट्रीम विलंब इंटरफेसकडे असंक्रीय प्रार्थना
curl 'http://127.0.0.1:8787/fetch'

# JSPI आणि connect() द्वारे स्थानिक 19999 पोर्ट TCP echo सेवाकडे प्रार्थना
curl 'http://127.0.0.1:8787/tcp'

# TCP द्वारे example.com:80 कडे मूळ HTTP/1.0 प्रार्थना पाठवा
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

रेपो कोड <https://mooncf-app.5kk.workers.dev/> वर देखील बसवले आहे, वरील कमांडमधील `http://127.0.0.1:8787` ला ऑनलाइन पत्त्याने बदलल्यास थेट प्रवेश करता येईल (ऑनलाइन TCP मर्यादा पायरी 4 पाहा).

### पायरी 2: स्ट्रिंग ज़ीरो-कॉपी (JS String Builtins)

JS String Builtins नसल्यास, JS आणि Wasm मध्ये स्ट्रिंग देणघेतीसाठी रेषीय स्मृतीद्वारे एन्कोडिंग रूपांतरण आणि प्रतिलिपि करणे आवश्यक असते. या वैशिश्ट्य सुरू केल्यानंतर, MoonBit चे `String` थेट V8 च्या मूळ JS स्ट्रिंग संदर्भाला जुळते, फंक्शन पॅरामीटर, परती आणि स्ट्रिंग जोडणी यांमध्ये रेषीय स्मृतीची प्रतिलिपि आवश्यक नसते.

मुळ पॅकज संरचना फाइल `src/moon.pkg` खालीलप्रमाणे आहे:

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

`foreign_library` म्हणजे मुळ पॅकज होस्टला बोलवायसाठी लायब्ररी मॉड्यूल म्हणून संकलित होते. उपपॅकज `src/text/moon.pkg`, `src/fetch/moon.pkg` आणि `src/tcp/moon.pkg` ला `pkgtype(kind: "library")` म्हणून घोषित केले आहे आणि समान `wasm-gc` लिंकिंग पर्याय सेट केले आहेत.

`src/app.mbt` मध्ये `#export_name(...)` द्वारे प्रवेश फंक्शन निर्यात केले जाते, `src/text/text.mbt` मध्ये थेट प्रमाणित स्ट्रिंग पद्धती वापरल्या जातात:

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

`"Hello 世界 👋"` प्रविष्ट केल्यास, `/analyze` परत करते `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` ला 2 UTF-16 कोड युनिट्स घेते, त्यामुळे `length()` `11` असते, Unicode कोड पॉइंटनुसार मोजलेली `char_length()` `10` असते, आणि `rev()` प्रतिनिधित्व जोडी तोडत नाही.

होस्ट बाजूस `workerd.capnp` मध्ये सुसंगतता धजकी उघडणे आवश्यक आहे:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

ही धजकी नसल्यास, `workerd` `wasm:js-string` ला साधारण इम्पोर्ट म्हणून शोधेल, ज्यामुळे संस्थापन अयशस्वी होईल.

`lib/wasm.js` द्वारे `_build/mooncf.wasm` चे विश्लेषण केल्यास सर्व स्थिर imports दिसतात:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 स्ट्रिंग स्थिर global
```

आणि `workerd` रनटाईम मध्ये `GET /` कडे अमल केल्यास, `WebAssembly.Module.imports()` फक्त `env` परत करतो, कारण builtins आणि स्ट्रिंग स्थिर embedder ने थेट पुरवले आहेत.

### पायरी 3: असंक्रीय `fetch` (JSPI)

`moonbitlang/core/async` मध्ये सध्या `wasm-gc` घटना-चक्र अमलबजावणी नाही, थेट `@async.sleep` हा `sleep() is unimplemented on WASM backend` अशी त्रुटी दाखवतो. या प्रकल्पात JSPI द्वारे असंक्रीय I/O जोडले जाते: MoonBit बाजूस एकसंस्कृत फंक्शन लेखन ठेवले जाते, प्रतीक्षा कालावधीत V8 Wasm कॉल स्टॅक स्थगित आणि पुनर्स्थापित करते.

प्रथम `src/fetch/fetch.mbt` मध्ये समकालिक स्वाक्षरीनुसार होस्टचे आयात फंक्शन `env.fetch` घोषित करा:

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

त्यानंतर `src/worker/wasm.js` च्या दोन्ही बाजूंना JSPI पॅकेजिंग तयार करा: अॅसिंक्रोनस आयाताला `WebAssembly.Suspending` ने पॅकेज करा आणि अॅसिंक्रोनस एंट्रीला `WebAssembly.promising` वापरून `Promise` परत करणाऱ्या फंक्शनमध्ये एक्सपोर्ट करा:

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

सस्पेंड आणि रिझ्यूम प्रक्रिया सत्यापित करण्यासाठी `src/worker/upstream.js` मध्ये `await scheduler.wait(ms)` वापरून वास्तविक अॅसिंक्रोनस विलंब तयार करा:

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

`/fetch?path=/delay?ms=300&text=...` विनंती केल्यावर V8 `fetchSummary` मार्फत Wasm मध्ये प्रवेश करते; `host_fetch` कॉल केल्यानंतर `Suspending` आयात आल्याने सध्याचा स्टॅक फ्रेम सस्पेंड होतो; `upstream.js` ची प्रतिक्रिया परत आल्यावर V8 स्टॅक फ्रेम पुनर्स्थापित करून `summarize` सुरू ठेवते आणि अखेरीस `Promise` पूर्ण करते.

### चरण 4: नेटिव्ह TCP (`cloudflare:sockets`)

आउटबाउंड TCP साठीही तेच JSPI यंत्रणा पुन्हा वापरली जाते. `src/tcp/tcp.mbt` मध्ये `host_tcp` आयात घोषित करून पहिली 64 अक्षरे कापून सारांश परत दिला जातो:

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

`src/worker/tcp.js` मध्ये Cloudflare Workers च्या `connect()` कॉल करून कनेक्शन स्थापित करून स्ट्रीम डेटा वाचणे-लिहिणे होते; एकाच वाचनाची कमाल मर्यादा `MAX_BYTES = 65536` आहे आणि समाप्तीच्या वेळी `finally` मध्ये सॉकेट बंद केले जाते:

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

`src/worker/wasm.js` मध्ये `tcpExchange` साठी `try/catch` लावले आहे; कनेक्शनमध्ये अपवाद आल्यास MoonBit कडे `"TCP_ERROR: <त्रुटीसंदेश>"` परत केले जाते.

स्थानिक कार्य करण्यासाठी `workerd` ला लोकल लूपबॅक आणि नेटवर्कवरील प्रवेशाची अनुमती देणे आवश्यक आहे. `workerd.capnp` मध्ये `internet` सेवा कॉन्फिगर केली आहे:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

संबंधित `lib/tcp-server.js` हे `127.0.0.1:19999` वर लिसन करते; डेटा प्राप्त झाल्यावर `"echo:" + payload` परत लिहून कनेक्शन बंद करते. स्वतंत्र स्थानिक `workerd` मध्ये `/tcp` चाचण्या सर्व यशस्वी होतात; सध्याच्या चाचणी खात्यावर Cloudflare उत्पादन वातावरणात `connect()` केल्यास `TCP_ERROR: proxy request failed` परत येते, त्यामुळे `./dist.js` डीफॉल्टने ऑनलाइन TCP सत्यापन वगळते; `CF_TEST_TCP=1 ./dist.js` वापरून ते बलात्कारितपणे चालवता येते.

### चरण 5: आकार अनुकूलन (`moon-wasm-opt`)

`lib/build.js` हे `release` कंपाइलेशननंतर MoonBit टूलचेनमध्ये समाविष्ट असलेले `moon-wasm-opt` (Binaryen 125) वापरून दुय्यम अनुकूलन करते:

| टप्पा | आकार |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB कमी, 35.9% घट) |
| Brotli कंप्रेशननंतर | `1.8 KB` |

वापरलेले कमांड पुढीलप्रमाणे आहेत:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

पॅरामीटर्सचे कार्य तीन गटांमध्ये विभागलेले आहे:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, रेफरन्स टाइप्स आणि मल्टिवॅल्यू सपोर्ट सक्रिय करते.
- `-O4 --converge`: कमाल स्तरावरील अनुकूलन करते आणि आकार आणखी बदलेपर्यंत पुनरावृत्ती करते.
- `--strip-debug --strip-producers --strip-target-features`: डीबगिंग माहिती आणि रनटाइमशी असंबंधित मेटाडेटा सेक्शन काढून टाकते.

दोन प्रकारचे पॅस सक्रिय करता येत नाहीत: `--gto` / `--remove-unused-types` / `--type-merging` यांसाठी `--closed-world` गृहीतक आवश्यक असते, ज्यामुळे होस्ट `imports` असलेल्या लायब्ररी मॉड्यूल्समध्ये व्यत्यय येतो; `--minify-imports` आयातांची नावे बदलते, ज्यामुळे `workerd` च्या मॉड्यूल आणि बिल्ट-इन बाइंडिंग करारांमध्ये व्यत्यय येतो.

### चरण 6: रूटिंग, चाचणी आणि प्रकाशन

#### HTTP रूटिंग

| पद्धत | पथ | विवरण |
| --- | --- | --- |
| `GET` | `/` | रनटाइम, wasm exports आणि JSPI सपोर्टची माहिती |
| `GET` | `/hello?name=World` | स्ट्रिंग MoonBit मध्ये पाठवल्यानंतर स्वागतसंदेश जोडून परत केला जातो |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 लांबी, कोड पॉइंट्सची संख्या, पहिले अक्षर, पहिली 3 अक्षरे, उलट परिणाम |
| `POST` | `/echo` | विनंतीचा बॉडी स्ट्रिंग तसाच परत केला जातो (POST नसल्यास `405` परत येतो) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit, JSPI मार्फत अपस्ट्रीम `UPSTREAM.fetch` कॉल करते |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit, JSPI मार्फत `cloudflare:sockets` कॉल करते |
| इतर | इतर पथ | `404` `{ error: "not_found" }` परत केले जाते |

#### स्वयंचलित चाचणी आणि प्रकाशन

`./test.js` हे क्रमाने तीन सत्यापने पूर्ण करते: बिल्ड करून आकारातील घट तपासणे, `wasm:js-string` चे 5 exports आणि `wasm:js/string-constants` चे कॉन्स्टंट्स स्थिरपणे तपासणे, तसेच `workerd` आणि स्थानिक TCP echo सेवा सुरू करून `lib/cases.js` मधील सर्व HTTP/JSPI/TCP केसेस चालवणे.

ऑनलाइन डिप्लॉयमेंट `./dist.js` आणि `lib/cloudflare.js` वापरून थेट Cloudflare Workers REST API v4 कॉल करून पूर्ण केले जाते; `wrangler` इंस्टॉल करण्याची गरज नाही. डिप्लॉयमेंटपूर्वी `~/.config/token/cf.js` मध्ये (किंवा `CF_CONFIG` वापरून निर्दिष्ट केलेल्या पथात) `CF_ID` आणि `CF_TOKEN` एक्सपोर्ट करा:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers संपादन परवानगी असलेला API टोकन";
```

`./dist.js` चालवल्यानंतर, स्क्रिप्ट `.wasm` पुनः कम्पाइल करून ऑप्टिमाइझ करेल, `mooncf-upstream` व `mooncf-app` अपलोड करून `UPSTREAM` बाइंड करेल, दोघांचेही `workers.dev` उप-डोमेन सुरू करेल, आणि मग लाइव्ह पत्त्यावर `onlineCases` वैधता तपासणी करेल.

#### वारंवार वापरले जाणारे कमांड्स

| कमांड | स्पष्टीकरण |
| --- | --- |
| `bun install` | निर्भरता इंस्टॉल करा (`workerd` सह) |
| `./build.js` | बिल्ड, ऑप्टिमाइझ आणि `.wasm` व Brotli आकार ऑउटपुट करा |
| `./test.js` | बिल्ड, स्टॅटिक imports व लोकाल इंटेग्रेशन टेस्ट चालवा |
| `./dev.js` | लोकाल `workerd` (`127.0.0.1:8787`) व TCP echo सेवा (`127.0.0.1:19999`) सुरू करा |
| `./dist.js` | Cloudflare वर प्रकाशित करा व लाइव्ह वैधता तपासणी चालवा |
| `CF_TEST_TCP=1 ./dist.js` | प्रकाशित करा व लाइव्ह TCP वैधता तपासणी सक्तीने चालवा |

## पाच, पुढील पायऱ्यांचे नियोजन

सध्याचे प्रकल्प `wasm-gc`, JS String Builtins, JSPI व `cloudflare:sockets` यांचा एकत्रित वापर यशस्वीरित्या ठरवले आहे. याआधारित पुढील नियोजनात ही क्षमता स्वतंत्र PostgreSQL व Redis क्लायंट लाइब्ररी म्हणून विस्तारित केली जाणार आहे:

1. **बायट-स्ट्रीम ट्रान्सफर स्तर (`mooncf/socket`)**: सध्याची एकदाची टेक्स्ट विनंती लांब-जोडलेल्या बिनरी बायट-स्ट्रीम (`Bytes` / `Uint8Array`) वाचन-लेखन पूळ बनवेल, `secureTransport: "off" | "on" | "starttls"` समर्थन, `socket.startTls()` ॲपग्रेड व टाइमआउट हाताळणी देईल.
2. **Redis क्लायंट (`mooncf/redis`)**: शुद्ध MoonBit मध्ये RESP2 / RESP3 स्ट्रीमिंग पार्सिंग व ॲन्कोडिंग, `AUTH` / `HELLO`, वारंवार वापरल्या जाणाऱ्या KV/Hash/List/ZSet कमांड्स, Pipeline व `MULTI` / `EXEC` समर्थन.
3. **PostgreSQL क्लायंट (`mooncf/pg`)**: शुद्ध MoonBit मध्ये Wire Protocol v3, ज्यात `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 प्रमाणीकरण, Simple/Extended Query पैरामीटराइझ्ड क्वेरी, ट्रान्झॅक्शन व वारंवार वापरले जाणारे प्रकार डीकोडिंग अंतर्भूत.

## सहा, संदर्भ साहित्य

- [MoonBit अधिकृत ब्लॉग: JS String Builtins समर्थन स्पष्टीकरण](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit अधिकृत दस्तऐवज](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC प्रस्ताव रेपॉझिटरी](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins प्रस्ताव](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) प्रस्ताव](https://github.com/WebAssembly/js-promise-integration)
- [V8 अधिकृत ब्लॉग: WebAssembly JSPI API चा परिचय](https://v8.dev/blog/jspi)
- [Cloudflare workerd स्रोत-कोड रेपॉझिटरी](https://github.com/cloudflare/workerd)
- [Cloudflare Workers दस्तऐवज: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers दस्तऐवज: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf लाइव्ह डेमो पत्ता](https://mooncf-app.5kk.workers.dev/)
