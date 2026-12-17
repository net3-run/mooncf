# mooncf

MoonBit `wasm-gc` এবং স্বাধীন `workerd`-এর একটি ন্যূনতম প্র্যাকটিস প্রজেক্ট। বর্তমানে HTTP রাউটিং, JS String Builtins জিরো-কপি স্ট্রিং, JSPI অ্যাসিঙ্ক `fetch` এবং `cloudflare:sockets` TCP কানেকশন — সবকিছু চালানো হয়েছে; অপ্টিমাইজেশনের পর `.wasm` সাইজ 4.0 KB (Brotli কমপ্রেশনের পর 1.8 KB)।

এই বেসলাইনের উপর ভিত্তি করে, প্রজেক্টের পরবর্তী ধাপ হবে Cloudflare `connect()`-এর ওপর ভিত্তি করে MoonBit `wasm-gc`-এর জন্য PostgreSQL (Wire Protocol v3) এবং Redis (RESP2 / RESP3) ন্যাটিভ কানেকশন লাইব্রেরি বানানো।

## ১. প্রসঙ্গ

Cloudflare Workers এবং এর ওপেন-সোর্স রানটাইম `workerd` V8 Isolates-এ চলে, যেখানে স্ক্রিপ্ট প্যাকেজের আকার ও কোল্ড স্টার্টের সময়ের ওপর কঠোর সীমাবদ্ধতা রয়েছে। এমন পরিবেশে JavaScript-বহির্ভূত ভাষা অন্তর্ভুক্ত করা অতীতে মূলত তিনটি বাধার কারণে আটকে যেত:

- **রানটাইমের আকার**: গার্বেজ কালেকশনসহ ভাষা (যেমন Go) সাধারণত রানটাইম ও GC-কে একসঙ্গে `.wasm`-এ প্যাক করে, আকার প্রায়ই কয়েক MB পর্যন্ত পৌঁছায়; Rust-এর আকার ছোট হলেও ব্যবসায়িক লজিকে ওনারশিপ ও `wasm-bindgen` গ্লু হ্যান্ডল করতে হয়।
- **স্ট্রিং এনকোডিং-ডিকোডিংয়ের অতিরিক্ত খরচ**: প্রচলিত Wasm-এ নেটিভ স্ট্রিং টাইপ নেই; প্রতিবার JS
- **অ্যাসিঙ্ক I/O অ্যাডাপ্টেশন**: এজ লজিক প্রচুর পরিমাণে `fetch` ও নেটওয়ার্ক কানেকশনের ওপর নির্ভরশীল, প্রচলিত সিঙ্ক Wasm সরাসরি JS `Promise` অপেক্ষা করতে পারে না, আর Asyncify ইনস্ট্রুমেন্টেশন ব্যবহার করলে আউটপুটের আকার আরও বাড়িয়ে ফেলে।

MoonBit ও তিনটি WebAssembly ফিচার একসাথে এই তিন ধরনের সমস্যার সমাধান করে:

- **WasmGC**: অবজেক্ট লেআউট ও গার্বাজ কালেকশন সরাসরি হোস্ট V8 ইঞ্জিনের ওপর ফেরত দেওয়া হয়, `.wasm`-এ রানটাইম প্যাক করার প্রয়োজন হয় না।
- **JS String Builtins**: `wasm:js-string` ও `wasm:js/string-constants`-এর মাধ্যমে MoonBit `String` সরাসরি V8-এর JS স্ট্রিং অবজেক্টের সাথে ম্যাপ হয়, ফলে জিরো-কপি পারামিটার পাস ও রিটার্ন সম্ভব হয়।
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` ও `WebAssembly.promising`-এর মাধ্যমে V8 Wasm কল স্ট্যাক সাসপেন্ড ও রিজ্যুম করে, যাতে MoonBit সাধারণ সিঙ্ক সিনট্যাক্সে হোস্টের অ্যাসিঙ্ক API কল করতে পারে।

পুরনো `workerd` স্ট্যাটিক `.wasm` মডিউল লোড করার সময় JS String Builtins-এর জন্য প্রয়োজনীয় কম্পাইল অপশন পাস করত না, ফলে `wasm:js-string` সহ মডিউল ইনস্ট্যান্সিয়াসন ব্যর্থ হতো। নতুন `workerd` (এই নিবন্ধে যাচাইকৃত ভার্সন `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` কম্প্যাটিবিলিটি ফ্ল্যাগ যোগ করেছে এবং একসাথে নেটিভ JSPI প্রদান করে, যাতে এই কম্বিনেশন লোকাল ও প্রোডাকশনে সম্পূর্ণভাবে চালাতে পারে।

## দুই, লক্ষ্য

1. একটি সরাসরি ভেঙে পুনঃব্যবহারযোগ্য MoonBit `wasm-gc` + `workerd` ন্যূনতম প্রকল্প টেমপ্লেট প্রদান করা হয়।
2. `JS String Builtins`-এর ASCII, চীনা ও ইমোজি সারপ্রক্সি জোড়ার উপর শূন্য-কপি সংযোগ যাচাই করা হয়।
3. JSPI ব্রিজের মাধ্যমে অ্যাসিঙ্ক `fetch` ও `cloudflare:sockets` আউটবাইন্ডিং TCP সংযোগ যাচাই করা হয়।
4. `moon-wasm-opt` সাইজ ক্লাইপিং প্যারামিটার, লোকাল অটোমেটেড টেস্ট এবং Cloudflare API পাবলিশ স্ক্রিপ্ট দেওয়া হয়, যাতে পরে PostgreSQL / Redis কানেকশন লাইব্রেরি প্যাকেজিংয়ের মৌলিক ভিত্তি তৈরি হয়।

## তিন, কাঠামো ও টুলচেইন

### কল সম্পর্ক

```mermaid
flowchart TD
    Client["HTTP ক্লায়েন্ট (curl / ব্রাউজার)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP রাউটিং"]
        WasmJS["src/worker/wasm.js — JSPI র‍্যাপার (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"রপ্তানিকৃত ফাংশন কল"| WasmJS
        WasmJS <-->|"শূন্য-কপি String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI সাসপেন্ড/রিজিউম)"| Upstream
        Wasm -.->|"env.tcp (JSPI সাসপেন্ড/রিজিউম)"| TcpJS
    end

    TcpJS -->|"connect() আউটবাইন্ডিং TCP"| TcpSrv["TCP সার্ভিস (127.0.0.1:19999 / পাবলিক নেট)"]
```

`index.js` অনুরোধ গ্রহণ ও রাউট বণ্টনের দায়িত্বে থাকে, `wasm.js` `.wasm` ইনস্ট্যান্স করা এবং JSPI দিয়ে অ্যাসিঙ্ক ক্ষমতা ব্রিজ করার দায়িত্বে থাকে, স্ট্রিং প্রক্রিয়াকরণ ও ফলাফল গঠন `_build/mooncf.wasm`-এ চলে।

### ডিরেক্টরি তালিকা

**MoonBit সোর্স কোড (`src/`)**

- `src/moon.pkg`: রুট প্যাকেজ কনফিগ, `foreign_library` টাইপ ও `wasm-gc` লিংক অপশন ঘোষণা
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` রপ্তানি করে
- `src/text/`: `text.mbt` ও `moon.pkg`, স্ট্রিং সংযোগ ও Unicode বিশ্লেষণ
- `src/fetch/`: `fetch.mbt` ও `moon.pkg`, `env.fetch` আমদানি করে রেসপন্স সারসংক্ষেপ ফেরত দেয়
- `src/tcp/`：`tcp.mbt` ও `moon.pkg`，`env.tcp` ইম্পোর্ট করে TCP রেসপন্সের সারসংক্ষেপ ফেরত দেয়

**Worker হোস্ট স্তর（`src/worker/`）**

- `src/worker/index.js`：`workerd`-এর এন্ট্রি পয়েন্ট ও HTTP রাউটিং
- `src/worker/wasm.js`：wasm ইনস্ট্যান্স করে JSPI দিয়ে `fetch` / `tcp` প্যাকেজ করে
- `src/worker/tcp.js`：`cloudflare:sockets`-এর `connect()` রিড-রাইট বাস্তবায়ন
- `src/worker/upstream.js`: `scheduler.wait()` বিলম্বসহ আপস্ট্রিম Worker

**কনফিগারেশন ও স্ক্রিপ্ট (মূল ডিরেক্টরি ও `lib/`)**

- `workerd.capnp`: স্থানীয় স্বাধীন `workerd` কনফিগারেশন
- `moon.mod`, `package.json`: MoonBit মডুল এবং Bun নির্ভরতা তালিকা
- `build.js` / `lib/build.js`: MoonBit কম্পাইল, `moon-wasm-opt` সংকোচন ও Brotli আকার পরিসংখ্যান
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: স্ট্যাটিক imports পরীক্ষা ও `workerd` ইন্টিগ্রেশন টেস্ট
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: স্থানীয় `workerd` ও TCP echo সেবা শুরু
- `dist.js` / `lib/cloudflare.js`: Cloudflare API দিয়ে Worker আপলোড ও অনলাইন যাচাই

### টুলচেইন সংস্করণ

# টুল | সংস্করণ
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## চতুর্থ, ধাপে ধাপে কার্যকর

### ধাপ ১: প্রথমে চালু করা

নির্ভরতা ইনস্টল করার পর `./test.js` চালালে, নিশ্চিত হন যে স্থানীয় MoonBit, Bun এবং `workerd` সুষ্ঠুভাবে সমন্বয়ে কাজ করছে:

```sh
bun install
./test.js
```

টেস্ট পাস হলে নিচের আউটপুট দেখা যাবে:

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

বিভিন্ন রুটে হাতে-কলমে রিকোয়েস্ট করতে চাইলে `./dev.js` চালিয়ে স্থানীয় সেবা শুরু করুন। স্ক্রিপ্টটি একসাথে `127.0.0.1:8787` (HTTP) এবং `127.0.0.1:19999` (TCP echo) শুনবে:

```sh
./dev.js
```

এরপর `curl` দিয়ে ইন্টারফেস যাচাই করা যাবে:

```sh
# রানটাইম, এক্সপোর্টেড ফাংশন ও JSPI সাপোর্টের অবস্থা
curl http://127.0.0.1:8787/

# চাইনিজ প্যারামিটার পাস করে সালামের স্ট্রিং ফেরত পাওয়া
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, চাইনিজ ও ইমোজি মিশ্র স্ট্রিং বিশ্লেষণ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST মাল্টিলাইন টেক্সট রান্ড-ট্রিপ
curl -X POST --data-binary 'line1
হ্যালো 👋' http://127.0.0.1:8787/echo

# JSPI দিয়ে আপস্ট্রিম বিলম্ব ইন্টারফেসে অসিঙ্ক রিকোয়েস্ট
curl 'http://127.0.0.1:8787/fetch'

# JSPI ও connect() দিয়ে স্থানীয় 19999 পোর্টের TCP echo সেবায় রিকোয়েস্ট
curl 'http://127.0.0.1:8787/tcp'

# TCP দিয়ে example.com:80-এ মূল HTTP/1.0 রিকোয়েস্ট পাঠানো
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

রিপোজিটরির কোড <https://mooncf-app.5kk.workers.dev/>-এও ডিপ্লয় করা হয়েছে; উপরের কমান্ডে `http://127.0.0.1:8787`-কে অনলাইন ঠিকানা দিয়ে প্রতিস্থাপন করলেই সরাসরি accede করা যাবে (অনলাইন TCP-এর সীমাবদ্ধতা ধাপ ৪-এ দেখুন)।

### ধাপ ২: স্ট্রিং জিরো-কপি (JS String Builtins)

JS String Builtins না থাকলে, JS ও Wasm-এর মধ্যে স্ট্রিং বিনিময়ে লিনিয়ার মেমোরি দিয়ে এনকোডিং রূপান্তর ও কপি করতে হয়। এই ফিচার চালু করলে MoonBit-এর `String` সরাসরি V8-এর নেটিভ JS স্ট্রিং রেফারেন্সের সাথে মিলে যায়, ফাংশন প্যারামিটার পাস, রিটার্ন এবং স্ট্রিং কন্টেনেশনে আর লিনিয়ার মেমোরি কপি হয় না।

রুট প্যাকেজ কনফিগ ফাইল `src/moon.pkg` নিম্নরূপ:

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

`foreign_library` নির্দেশ করে যে রুট প্যাকেজটি হোস্ট কলের জন্য লাইব্রেরি মডিউল হিসেবে কম্পাইল হবে। সাবপ্যাকেজ `src/text/moon.pkg`, `src/fetch/moon.pkg` এবং `src/tcp/moon.pkg` কে `pkgtype(kind: "library")` হিসেবে ঘোষণা করা হয়েছে এবং একই `wasm-gc` লিংক অপশন কনফিগার করা হয়েছে।

`src/app.mbt`-এ `#export_name(...)` ব্যবহার করে এন্ট্রি পয়েন্ট ফাংশন এক্সপোর্ট করা হয়, `src/text/text.mbt`-এ সরাসরি স্ট্যান্ডার্ড স্ট্রিং মেথড ব্যবহার করা হয়েছে:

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

`"Hello 世界 👋"` পাস করলে, `/analyze` ফেরত দেয় `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`। ইমোজি `👋` ২টি UTF-16 কোড ইউনিট জায়গা নেয়, তাই `length()` হলো `11`, ইউনিকোড কোডপয়েন্ট অনুসারে `char_length()` হলো `10`, এবং `rev()` প্রক্সি-পেয়ার ভাঙবে না।

হোস্ট পক্ষ `workerd.capnp`-এ কম্প্যাটিবিলিটি ফ্ল্যাগ চালু করা আবশ্যক:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

এই ফ্ল্যাগ না থাকলে `workerd` `wasm:js-string` কে সাধারণ import হিসেবে খুজবে, ফলে ইনস্ট্যান্সিয়াসেশন ব্যর্থ হবে।

`lib/wasm.js` দিয়ে `_build/mooncf.wasm` বিশ্লেষণ করলে সব স্ট্যাটিক imports দেখা যাবে:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: ১৮টি স্ট্রিং কনস্ট্যান্ট global
```

`workerd` রানটাইমে `GET /` অ্যাক্সেস করলে `WebAssembly.Module.imports()` শুধু `env` ফেরত দেবে, কারণ builtins এবং স্ট্রিং কনস্ট্যান্ট embedder সরাসরি সরবরাহ করে।

### ধাপ ৩: অসিঙ্ক `fetch` (JSPI)

`moonbitlang/core/async`-এ বর্তমানে `wasm-gc` ইভেন্ট লুপ বাস্তবায়ন নেই; সরাসরি `@async.sleep` কল করলে `sleep() is unimplemented on WASM backend` এরর দেখায়। এই প্রকল্পে JSPI ব্যবহার করে অসিঙ্ক I/O যুক্ত করা হয়েছে: MoonBit পক্ষ সিঙ্ক্রোনাস ফাংশন লেখা বজায় রাখে, অপেক্ষাকালীন V8 Wasm কল স্ট্যাক সাসপেন্ড ও রিউম করে।

প্রথমে `src/fetch/fetch.mbt`-এ সিঙ্ক্রোনাস সিগনেচার অনুসারে হোস্ট ইমপোর্ট ফাংশন `env.fetch` ঘোষণা করুন:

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

এরপর `src/worker/wasm.js`-এ উভয় পক্ষে JSPI র‍্যাপিং সাজান: অ্যাসিঙ্ক ইমপোর্ট `WebAssembly.Suspending` দিয়ে র‍্যাপ করুন, অ্যাসিঙ্ক এন্ট্রি `WebAssembly.promising` দিয়ে এক্সপোর্ট করে `Promise` রিটার্ন করা ফাংশন হিসেবে প্রকাশ করুন:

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

সাস্পেনশন ও রিস্যুম্পশন প্রক্রিয়া যাচাই করতে, `src/worker/upstream.js` `await scheduler.wait(ms)` ব্যবহার করে প্রকৃত অ্যাসিঙ্ক ডেলী তৈরি করে:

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

`/fetch?path=/delay?ms=300&text=...` রিকোয়েস্ট করলে V8 `fetchSummary` দিয়ে Wasm-এ প্রবেশ করে, `host_fetch` কল করে `Suspending` ইমপোর্টে প্রত্যাহার হয়ে বর্তমান স্ট্যাক ফ্রেমটি সাস্পেন্ড করে; `upstream.js`-এর রেসপন্স ফেরালে V8 স্ট্যাক ফ্রেমটি রিস্যুম করে `summarize` চালাতে থাকে এবং অবশেষে `Promise`-টি ফুলফিল করে।

### ধাপ ৪: নেটিভ TCP (`cloudflare:sockets`)

আউটবাউন্ড TCP একই JSPI মেকানিজম পুনরায় ব্যবহার করে। `src/tcp/tcp.mbt` `host_tcp` ইমপোর্ট ঘোষণা করে এবং প্রথম 64 অক্ষর কেটে সারসংক্ষেপ রিটার্ন করে:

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

`src/worker/tcp.js` Cloudflare Workers-এর `connect()` কল করে সংযোগ স্থাপন করে ও স্ট্রিম ডেটা পড়ে-লিখে, একটি পড়ার সীমা `MAX_BYTES = 65536`, শেষে `finally`-তে সকেট বন্ধ করে:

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

`src/worker/wasm.js`-এ `tcpExchange`-এর চারপাশে `try/catch` যোগ করা হয়েছে; সংযোগ ত্রুটির ক্ষেত্রে MoonBit-কে `"TCP_ERROR: <ত্রুটি_বিবরণ>"` রিটার্ন করে।

লোকাল রানে `workerd`-কে লোকাল লুপব্যাক ও নেটওয়ার্ক এক্সেস দেওয়া আবশ্যক। `workerd.capnp`-এ `internet` সার্ভিস কনফিগার করা হয়েছে:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

সংলগ্ন `lib/tcp-server.js` `127.0.0.1:19999`-এ লিসেন করে, ডেটা পেয়ে `"echo:" + payload` লিখে সংযোগটি বন্ধ করে। স্থানীয় স্বাধীন `workerd`-এ `/tcp` টেস্ট সব পাস করে; বর্তমান টেস্ট অ্যাকাউন্ট Cloudflare লাইভ ইনভায়রনমেন্টে `connect()` চালালে `TCP_ERROR: proxy request failed` ফেরত দেয়, তাই `./dist.js` ডিফল্টভাবে লাইভ TCP ভ্যালিডেশন স্কিপ করে; `CF_TEST_TCP=1 ./dist.js` দিয়ে জোর করে চালাতে পারেন।

### ধাপ ৫: সাইজ অপটিমাইজেশন (`moon-wasm-opt`)

`lib/build.js` `release` কম্পাইলেশনের পর MoonBit টুলচেইন-এর সাথে বান্ডল করা `moon-wasm-opt` (Binaryen 125) কল করে দ্বিতীয়বারের অপটিমাইজেশন করে:

| ধাপ | সাইজ |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB কমে, 35.9% হ্রাস) |
| Brotli কমপ্রেসন পরে | `1.8 KB` |

ব্যবহৃত কমান্ডসমূহ নিম্নরূপ:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

প্যারামিটার কার্যগুলি তিনটি গ্রুপে বিভক্ত:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, রিফারেন্স টাইপ ও মাল্টিভ্যালু সাপোর্ট চালু করে।
- `-O4 --converge`: সর্বোচ্চ লেভেলের অপটিমাইজেশন করে, সাইজ আর পরিবর্তন না করা পর্যন্ত ইটারেট করে।
- `--strip-debug --strip-producers --strip-target-features`: ডিবাগ তথ্য ও নন-রানটাইম মেটাডেটা সেকশন সরিয়ে দেয়।

দুই ধরনের পাস চালু করা যাবে না: `--gto` / `--remove-unused-types` / `--type-merging`-এর জন্য `--closed-world` অনুমান প্রয়োজন, যা হোস্ট `imports`-সহ লাইব্রেরি মডিউল ভাঙিয়ে দেবে; `--minify-imports` ইমপোর্ট নাম পরিবর্তন করে, `workerd`-এর মডিউল ও বিল্ট-ইন বাইন্ডিং কনভেনশন নষ্ট করে দেবে।

### ধাপ ৬: রাউটিং, টেস্টিং ও ডিপ্লয়মেন্ট

#### HTTP রাউটিং

| মেথড | পথ | বিবরণ |
| --- | --- | --- |
| `GET` | `/` | রানটাইম, wasm এক্সপোর্ট ও JSPI সাপোর্ট তথ্য |
| `GET` | `/hello?name=World` | স্ট্রিংটি MoonBit-এ পাঠিয়ে স্যালুত সংযোজনের পর রিটার্ন করে |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 দৈর্ঘ্য, কোডপয়েন্ট সংখ্যা, প্রথম অক্ষর, প্রথম 3 অক্ষর, উল্টানোর ফলাফল |
| `POST` | `/echo` | রিকোয়েস্ট বডি স্ট্রিং রোউন্ড-ট্রিপ (অন্য মেথডে `405` রিটার্ন) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI-তে আপস্ট্রিম `UPSTREAM.fetch` কল করে |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI-তে `cloudflare:sockets` কল করে |
| অন্যান্য | অন্যান্য পথ | `404` `{ error: "not_found" }` রিটার্ন করে |

#### স্বয়ংক্রিয় টেস্টিং ও ডিপ্লয়মেন্ট

`./test.js` ধারাবাহিকভাবে তিনটি যাচাই সম্পন্ন করে: বিল্ড করে সাইজ হ্রাস যাচাই, `wasm:js-string`-এর 5টি এক্সপোর্ট ও `wasm:js/string-constants`-এর ধ্রুবক স্ট্যাটিক চেক, এবং `workerd` ও লোকাল TCP ইকো সার্ভিস চালিয়ে `lib/cases.js`-এর সব HTTP/JSPI/TCP কেস চালায়।

লাইভ ডিপ্লয়মেন্ট `./dist.js` ও `lib/cloudflare.js` Cloudflare Workers REST API v4 সরাসরি কল করে সম্পন্ন হয়, `wrangler` ইনস্টল করার দরকার নেই। ডিপ্লয় করার আগে `~/.config/token/cf.js`-এ (অথবা `CF_CONFIG` দিয়ে পথ নির্দিষ্ট করে) `CF_ID` ও `CF_TOKEN` এক্সপোর্ট করুন:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers সম্পাদনা অনুমতিসহ API Token";
```

`./dist.js` চালু করার পর, স্ক্রিপ্টটি `.wasm` আবার কম্পাইল ও অপ্টিমাইজ করবে, `mooncf-upstream` ও `mooncf-app` আপলোড করে `UPSTREAM`-এর সাথে সংযুক্ত করবে, দুটির `workers.dev` সাবডোমেইন চালু করবে, এবং লাইভ ঠিকানায় `onlineCases` যাচাই চালাবে।

#### সাধারণ কমান্ড

| কমান্ড | বিবরণ |
| --- | --- |
| `bun install` | নির্ভরতা ইনস্টল করুন (`workerd` সহ) |
| `./build.js` | বিল্ড, অপ্টিমাইজ এবং `.wasm` ও Brotli সাইজ আউটপুট করুন |
| `./test.js` | বিল্ড, স্ট্যাটিক imports ও স্থানীয় ইন্টিগ্রেশন টেস্ট চালাতে |
| `./dev.js` | স্থানীয় `workerd` (`127.0.0.1:8787`) ও TCP echo সার্ভিস (`127.0.0.1:19999`) শুরু করুন |
| `./dist.js` | Cloudflare-এ প্রকাশ করুন এবং লাইভ যাচাই চালাতে |
| `CF_TEST_TCP=1 ./dist.js` | প্রকাশ করুন এবং লাইভ TCP যাচাই বাধ্যতামূলকভাবে চালাতে |

## ৫. পরবর্তী পদক্ষেপ

বর্তমান প্রকল্পে `wasm-gc`, JS String Builtins, JSPI এবং `cloudflare:sockets`-এর সমন্বয় যাচাই করা হয়েছে। পরবর্তী পরিকল্পনায় এই সক্ষমতা থেকে স্বাধীন PostgreSQL ও Redis ক্লায়েন্ট লাইব্রেরিতে সম্প্রসারণ করা হবে:

1. **বাইট স্ট্রিম ট্রান্সফার লেয়ার (`mooncf/socket`)**: বর্তমান একক টেক্সট রিকোয়েস্টকে দীর্ঘ-সংযোগ বাইনারি বাইট স্ট্রিম (`Bytes` / `Uint8Array`) পড়া-লেখা ব্রিজিংয়ে রূপান্তর করা হবে, `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` আপগ্রেড এবং টাইমআউট হ্যান্ডলিং সমর্থনসহ।
2. **Redis ক্লায়েন্ট (`mooncf/redis`)**: বিশুদ্ধ MoonBit-এ RESP2 / RESP3 স্ট্রিমিং পার্সিং ও এনকোডিং বাস্তবায়ন, `AUTH` / `HELLO`, সাধারণ KV/Hash/List/ZSet কমান্ড, Pipeline এবং `MULTI` / `EXEC` সমর্থনসহ।
3. **PostgreSQL ক্লায়েন্ট (`mooncf/pg`)**: বিশুদ্ধ MoonBit-এ Wire Protocol v3 বাস্তবায়ন, যার মধ্যে রয়েছে `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 প্রমাণীকরণ, Simple/Extended Query প্যারামিটারাইজড কুয়েরি, লেন্ডিং এবং সাধারণ টাইপ ডিকোডিং।

## ৬. তথ্যসূত্র

- [MoonBit অফিশিয়াল ব্লগ: JS String Builtins সমর্থন বর্ণনা](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit অফিশিয়াল ডকুমেন্টেশন](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC প্রস্তাবনা রিপোজিটরি](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins প্রস্তাবনা](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) প্রস্তাবনা](https://github.com/WebAssembly/js-promise-integration)
- [V8 অফিশিয়াল ব্লগ: WebAssembly JSPI API পরিচিতি](https://v8.dev/blog/jspi)
- [Cloudflare workerd ওপেন সোর্স রিপোজিটরি](https://github.com/cloudflare/workerd)
- [Cloudflare Workers ডকুমেন্টেশন: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers ডকুমেন্টেশন: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf লাইভ ডেমো ঠিকানা](https://mooncf-app.5kk.workers.dev/)
