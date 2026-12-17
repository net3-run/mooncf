# mooncf

MoonBit `wasm-gc` আৰু স্বতন্ত্ৰ `workerd` ৰ এক সৰ্বনিম্ন প্ৰৱৃত্তিক প্ৰকল্প। বৰ্তমানলৈ HTTP ৰাউটিং, JS String Builtins জিৰ-কপি স্ট্ৰিং, JSPI এচিংক `fetch` আৰু `cloudflare:sockets` TCP সংযোগ — সকলো চলেই চলি আছে; অনুকৰণৰ পিছত `.wasm` আকাৰ 4.0 KB (Brotli সংকোচনৰ পিছত 1.8 KB)।

এই ভেটিৰ ওপৰত, প্ৰকল্পৰ পৰৱৰ্তী পদক্ষেপ হ'ব Cloudflare `connect()` ৰ ওপৰত ভিত্তি কৰি MoonBit `wasm-gc` ৰ বাবে PostgreSQL (Wire Protocol v3) আৰু Redis (RESP2 / RESP3) ৰ নেটিভ কানেকশ্বন লাইব্ৰেৰী এনক্যাপ্সুল কৰা।

## এক, প্ৰেক্ষাপট

Cloudflare Workers আৰু ইয়াৰ ওপেন-চ'ৰ্ট ৰানটাইম `workerd` V8 ইছোলেটত চলে, আৰু স্ক্ৰিপ্ট পেকেজ আকাৰ আৰু ক'ল্ট-ষ্টাৰ্ট আৰ্হত কঠোৰ সীমা থাকে। এনে পৰিৱেশত JavaScript-ৰ বাহিৰৰ ভাষা অনাৰ ক্ষেত্ৰত আগতে মূলতঃ তিনিটা বিষয়ত কাটা হৈছিল:

- **ৰানটাইম আকাৰ**: গাৰ্বেজ কেলেকশ্যন থকা ভাষা (যেনে Go) সাধাৰণতে ৰানটাইম আৰু GC দুয়োটাকে `.wasm`-ত পেক কৰিব লগা হয়, আকাৰ সাধাৰণতে কেই MB-মান হয়; Rust-ৰ আকাৰ সৰু হ'লেও বিজনেছ লজিকত অ'নাৰশিপ আৰু `wasm-bindgen` গ্লু হেঁচেলিব লগা হয়।
- **স্ট্ৰিং এনক'ড-ডিক'ড খৰচ**: পৰম্পৰাগত Wasm-ত নেটিভ স্ট্ৰিং টাইপ নাথাকে, সেয়ে প্ৰতিটো JS আৰু Wasm-ৰ মাজত স্ট্ৰিং বিনিময়ৰ সময়ত লিনিয়াৰ মেমেৰীত UTF-8 / UTF-16 ৰূপান্তৰ আৰু মেমেৰী কপি কৰিব লগা হয়।
- **এচিংক I/O পৰিপাটি**: এজ লজিকত `fetch` আৰু নেটৱৰ্ক সংযোগৰ ওপৰত প্ৰচণ্ড নিৰ্ভৰশীলতা থাকে; পৰম্পৰাগত চিংক Wasm-ত JS `Promise`-ক পোনকৈ ৰ'ব পৰা নহয়, আৰু Asyncify ইনস্ট্ৰুমেনটেচ্যন ব্যৱহাৰ কৰিলে আউটপুট আকাৰ আৰু বৃদ্ধি পায়।

MoonBit আৰু তিনিটা WebAssembly বৈশিষ্ট্যে একেলগে এই তিনি শ্ৰেণীৰ সমস্যা সমাধান কৰে:

- **WasmGC**: অবজেক্ট লেআউট আৰু গাৰ্বেজ কেলেকশ্যন পোনপটীয়াকৈ হ'ষ্ট V8 ইঞ্জিনৰ দায়িত্বত থাকে, `.wasm`-ত ৰানটাইম পেক কৰাৰ প্ৰয়োজন নাই।
- **JS String Builtins**: `wasm:js-string` আৰু `wasm:js/string-constants` ৰ জৰিয়তে MoonBit `String`-ক পোনপটীয়াকৈ V8-ৰ JS স্ট্ৰিং অবজেক্টৰ সৈতে মিলে, জিৰ-কপি প্যামেটাৰ পাছকৰণ আৰু প্ৰতিদান সম্ভৱ কৰি দায়।
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` আৰু `WebAssembly.promising` ৰ জৰিয়তে V8-য়ে Wasm ক'ল ষ্টেক স্তবিদ্ধ আৰু পুনৰুদ্ধাৰ কৰে, যাতে MoonBit-ত সাধাৰণ চিংক লেখনীত হ'ষ্টৰ এচিংক API কল কৰিব পাৰি।

প্ৰাৰম্ভিক `workerd`-ত ষ্টাটিক `.wasm` ম'ডুল ল'ড কৰোঁতে JS String Builtins-ৰ বাবে প্ৰয়োজনীয় কম্পাইল বিকল্প নদিয়াই, `wasm:js-string`-ৰ সৈতে থকা ম'ডুলৰ ইনষ্টান্সিয়েশ্যন ব্যৱহাৰ হৈছিল। নতুন `workerd` (ইয়াত প্ৰমাণ কৰা সংস্কৰণ `workerd@1.20261216.1` / V8 `16.0.141.12`) -ত `wasm_esm_integration_builtins` সংগতি চিহ্ন যোগ কৰা হৈছে, একেলগে নেটিভ JSPI প্ৰদান কৰে, যাতে এই সংযোজন স্থানীয় আৰু প্ৰডাক্চন দুয়োখনত সম্পূৰ্ণভাৱে চলিব পাৰে।

## দুই, লক্ষ্য

1. MoonBit `wasm-gc` + `workerd` ৰ এক সৰ্বনিম্ন প্ৰকল্প টেম্পলেট প্ৰদান কৰা, যি পোনপটীয়াকৈ ভাগ কৰি পুনৰ ব্যৱহাৰ কৰিব পাৰি।
2. ASCII, চিনেজ আৰু এম'জি প্ৰ'ক্সি পেয়াৰত `JS String Builtins` ৰ জিৰ-কপি বিনিময় প্ৰমাণ কৰা।
3. JSPI ৰ জৰিয়তে এচিংক `fetch` আৰু `cloudflare:sockets` ৰ বাহিৰালৈ TCP সংযোগ সোঁৱৰা প্ৰমাণ কৰা।
4. `moon-wasm-opt` ৰ আকাৰ কটা-কাটি পৰামিতি, স্থানীয় স্বয়ংসম্পূৰ্ণ পৰীক্ষা আৰু Cloudflare API প্ৰকাশ স্ক্ৰিপ্ট প্ৰদান কৰা, যাতে পৰৱৰ্তী PostgreSQL / Redis কানেকশ্বন লাইব্ৰেৰী এনক্যাপ্সুল কৰাৰ ভেটি মজবুত হয়।

## তিনি, সংগঠন আৰু টুলচেইন

### আহ্বান সম্পৰ্ক

```mermaid
flowchart TD
    Client["HTTP Client (curl / ব্ৰাউজাৰ)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP ৰুটিং"]
        WasmJS["src/worker/wasm.js — JSPI ৱ্ৰেপিং (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"এক্সপৰ্টেড ফাংক্ষন আহ্বান"| WasmJS
        WasmJS <-->|"জাৰা-কপ্ৰাই String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI স্থগিত/পুনৰুদ্ধাৰ)"| Upstream
        Wasm -.->|"env.tcp (JSPI স্থগিত/পুনৰুদ্ধাৰ)"| TcpJS
    end

    TcpJS -->|"connect() প্ৰস্থানমুখী TCP"| TcpSrv["TCP সেৱা (127.0.0.1:19999 / পাৰ্বলিক)"]
```

`index.js`-এ আবেদন গ্ৰহণ আৰু ৰুটিং বিভাজনৰ দায়িত্ব বহন কৰে, `wasm.js`-এ `.wasm` ইনষ্টাঞ্চিয়াছ কৰি JSPI-ৰে এসিংকৰ্ণাস ক্ষমতা জং কৰে, স্ট্ৰিং প্ৰক্ৰিয়া আৰু ফলাফল একতৰীকৰণ `_build/mooncf.wasm`-ত চলে।

### ডিৰেক্টৰী সূচী

**MoonBit মূল কোড（`src/`）**

- `src/moon.pkg`：ৰুট পেকেজ কনফিগ, `foreign_library` প্ৰকাৰ আৰু `wasm-gc` লিংকিং অপশন বিৱৰণ
- `src/app.mbt`：`hello` / `analyze` / `fetch_summary` / `tcp_exchange` এক্সপৰ্ট
- `src/text/`：`text.mbt` আৰু `moon.pkg`, স্ট্ৰিং সংযোগ আৰু Unicode বিশ্লেষণ
- `src/fetch/`：`fetch.mbt` আৰু `moon.pkg`, `env.fetch` ইমপৰ্ট কৰি উত্তৰ সারংশ উপৰি
- `src/tcp/`：`tcp.mbt` আৰু `moon.pkg`，`env.tcp` ইমপ'ৰ

**Worker হস্ট স্তৰ (`src/worker/`)**

- `src/worker/index.js`:`workerd` প্ৰৱেশদ্বাৰ আৰু HTTP ৰাউটিং
- `src/worker/wasm.js`:wasm ইনষ্টান্সিযাচন, আৰু JSPI ৰে `fetch` / `tcp` ৰ প্ৰিৱৰ্তন
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` পঢ়া-লিখা সংজ্ঞায়িত
- `src/worker/upstream.js`: `scheduler.wait()` বিলম্ব থকা আপষ্ট্ৰীম কৰ্কাৰ

**সংৰূপণ আৰু স্ক্ৰিপ্ট (মূল ফল্ডাৰ আৰু `lib/`)**

- `workerd.capnp`: স্থানীয় স্বাধীন `workerd` সংৰূপণ
- `moon.mod`, `package.json`: MoonBit মডিউল আৰু Bun নিৰ্ভৰশীলতা তালিকা
- `build.js` / `lib/build.js`: MoonBit সম্পাদন, `moon-wasm-opt` সংকোচন আৰু Brotli আকাৰ পৰিসংখ্যা
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: স্থিৰ imports পৰীক্ষা আৰু `workerd` সংযোজন পৰীক্ষা
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: স্থানীয় `workerd` আৰু TCP echo সেৱা আৰম্ভ কৰা
- `dist.js` / `lib/cloudflare.js`: Cloudflare API ৰে Worker আপল'ড আৰু অনলাইন প্ৰমাণ

### টুলচেইন সংস্কৰণ

| সঁজুলি | সংস্কৰণ |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## চাৰি, তৰ-তৰে হাতেৰে কাম

### প্ৰথম তৰ: প্ৰথমে চালু কৰা

নিৰ্ভৰশীলতা সুস্থাপন কৰি `./test.js` চলালে স্থানীয় MoonBit, Bun আৰু `workerd` সকলো স্বাভাৱিকভাৱে কাম কৰা নিশ্চিত হ'ব:

```sh
bun install
./test.js
```

পৰীক্ষাসমূহ পাৰ হ'লে ফলাফল তলত দিয়া দৰে:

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

প্ৰতিটো ৰুট হ'তে মেনুৱালি অনুৰোধ কৰিবলৈ `./dev.js` চলাই স্থানীয় সেৱা আৰম্ভ কৰক। এই স্ক্ৰিপ্টটো একেলগে `127.0.0.1:8787` (HTTP) আৰু `127.0.0.1:19999` (TCP echo) ত শ্ৰৱণ কৰে:

```sh
./dev.js
```

তাৰপিছত `curl` ৰে ইণ্টাফেচ পৰীক্ষা কৰিব পাৰি:

```sh
# ৰাণ্টটাইম, প্ৰকাশিত ফাংচন আৰু JSPI সহায় অৱস্থা
curl http://127.0.0.1:8787/

# চীনা ভাষাৰ পৰামিতি প্ৰদান কৰি অভিবাদন অক্ষৰ ৰাখে
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, চীনা ভাষা আৰু ইম'জি মিশ্ৰিত অক্ষৰ বিশ্লেষণ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST বহু-লৈন টেক্সট ঝাল-ফলা
curl -X POST --data-binary 'line1
নমস্কাৰ 👋' http://127.0.0.1:8787/echo

# JSPI ৰে আপষ্ট্ৰীম বিলম্ব ইণ্টাফেচলৈ অতি-চলন্ত অনুৰোধ
curl 'http://127.0.0.1:8787/fetch'

# JSPI আৰু connect() ৰে স্থানীয় 19999 পৰ্ট TCP echo সেৱালৈ অনুৰোধ
curl 'http://127.0.0.1:8787/tcp'

# TCP ৰে example.com:80 লৈ মৌলিক HTTP/1.0 অনুৰোধ পঠিয়াই দিয়া
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

ৰিপ'জ'ৰীৰ কোড <https://mooncf-app.5kk.workers.dev/> তও ছ'ট হৈ আছে, ওপৰৰ কমাণ্ডত `http://127.0.0.1:8787` ৰ ঠাইত অনলাইন ঠিকান সুস্থাপন কৰিলেই পোনপটীয়াকৈ প্ৰৱেশ কৰিব পাৰি (অনলাইন TCP ৰ সীমাৰ বিষয়ে ৪ তৰ চাওক)।

### দ্বিতীয় তৰ: অক্ষৰ শূন্য-কপি (JS String Builtins)

JS String Builtins নাথাকিলে, JS আৰু Wasm ৰ মাজত অক্ষৰ আদান-প্ৰদানৰ বাবে ৰৈখিক মেমৰীৰ জৰিয়তে এনক'ডিং ৰূপান্তৰ আৰু কপি কৰিবলগীয়া। এই বৈশিষ্ট্য চালু কৰিলে, MoonBit ৰ `String` পোনপটীয়াকৈ V8 ৰ মৌলিক JS অক্ষৰ ৰেফাৰেন্সৰ সৈতে জোডা খায়, ফাংচন প্ৰমাণ, প্ৰত্যাপন আৰু অক্ষৰ সংযোগত আরু ৰৈখিক মেমৰী কপি নহয়।

মূল পেকেজৰ সংৰূপণ ফাইল `src/moon.pkg` তলত দিয়া দৰে:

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

`foreign_library` মানে মূল পেকেজটো হ'ষ্টে আহ্বান কৰিবলগীয়া লাইব্ৰেৰী মডিউল হিচাপে সম্পাদিত হয়। উপ-পেকেজ `src/text/moon.pkg`, `src/fetch/moon.pkg` আৰু `src/tcp/moon.pkg` ক `pkgtype(kind: "library")` হিচাপে ঘোষণা কৰা হৈছে, আৰু একেই `wasm-gc` লিংক বিকল্প সংৰূপিত কৰা হৈছে।

`src/app.mbt` ৰে `#export_name(...)` ব্যৱহাৰ কৰি প্ৰৱেশ ফাংচন প্ৰকাশ কৰে, `src/text/text.mbt` পোনপটীয়াকৈ মানক অক্ষৰ পদ্ধতি ব্যৱহাৰ কৰে:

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

`"Hello 世界 👋"` প্ৰদান কৰিলে, `/analyze` ৰে `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` ৰাখে। ইম'জি `👋` ২টা UTF-16 কো'ড একক ঝিৰ, সেয়ে `length()` হৈছে `11`, Unicode কো'ড পইণ্টৰ পৰিমাণে `char_length()` হৈছে `10`, আৰু `rev()` ৰেও ছাৰ'গেট পে'ৰ নষ্ট নহয়।

হ'ষ্ট পক্ষৰে `workerd.capnp` ত সমস্বৰত্ব পতাকা চালু কৰিব লাগিব:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

এই পতাকা নাথাকিলে, `workerd` ৰে `wasm:js-string` ক সাধাৰণ import বিচাৰণ হিচাপে গ্ৰহণ কৰি, ইনষ্টান্চেশ্যন বিফল হ'ব।

`lib/wasm.js` ৰে `_build/mooncf.wasm` বিশ্লেষণ কৰিলে সকলো স্থিৰ imports দেখা পোৱা যায়:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 টা অক্ষৰ ধ্ৰুৱক গ্ল'বেল
```

`workerd` ৰাণ্টটাইমত `GET /` প্ৰৱেশ কৰিলে, `WebAssembly.Module.imports()` ৰে কেৱল `env` ৰাখে, কাৰণ builtins আৰু অক্ষৰ ধ্ৰুৱক embedder ৰে পোনপটীয়াকৈ প্ৰদান কৰে।

### তৃতীয় তৰ: অতি-চলন্ত `fetch` (JSPI)

`moonbitlang/core/async` ৰ এতিয়াও `wasm-gc` ইভেণ্ট লুপ সংজ্ঞায়িত নাই, পোনপটীয়াকৈ `@async.sleep` আহ্বান কৰিলে `sleep() is unimplemented on WASM backend` ত্ৰুটি দেখা দিব। এই প্ৰকল্পত অতি-চলন্ত I/O-ৰ বাবে JSPI ব্যৱহাৰ কৰা হৈছে: MoonBit পক্ষত স্থিৰ ফাংচন ৰীতি বজাই ৰাখে, প্ৰতিদেৰা V8 ৰে Wasm কল ষ্টেক ৰোধ আৰু পুনৰ আৰম্ভ কৰে।

প্ৰথমে `src/fetch/fetch.mbt`-ত সমন্বিত স্বাক্ষৰ অনুসৰি হোষ্টৰ ইম্প'ৰ্ট ফাংচন `env.fetch` ঘোষণা কৰক:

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

তাৰ পিছত `src/worker/wasm.js`-ৰ দুয়োফালে JSPI পেকেজিং কৰি লওক: এছিংক্ৰনাছ ইম্প'ৰ্টক `WebAssembly.Suspending`-ৰে পেকেজ কৰক, আৰু এছিংক্ৰনাছ এণ্ট্ৰিপইণ্টক `WebAssembly.promising`-ৰে `Promise` ঘূৰাই দিয়া ফাংচন হিচাপে এক্সপ'ৰ্ট কৰক:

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

পজিং আৰু ৰিজ্যুম্পশ্যন প্ৰক্ৰিয়াটো যাচাই কৰিবলৈ `src/worker/upstream.js`-ত `await scheduler.wait(ms)` ব্যৱহাৰ কৰি বাস্তৱ এছিংক্ৰনাছ বিলম্ব সৃষ্টি কৰা হয়:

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

`/fetch?path=/delay?ms=300&text=...` অনুৰোধ কৰিলে, V8-এ `fetchSummary`-ৰ জৰিয়তে Wasm-ত প্ৰৱেশ কৰে, `host_fetch` কল কৰি `Suspending` ইম্প'ৰ্টটো মিলোৱাৰ পিছত বৰ্তমানৰ ষ্টেক ফ্ৰেমটো পজ কৰে; `upstream.js`-এ প্ৰতিক্ৰিয়া ঘূৰাই দিয়াৰ পিছত V8-এ ষ্টেক ফ্ৰেমটো ৰিজ্যুম কৰি `summarize` কাৰ্য সম্পন্ন কৰে আৰু শেষত `Promise`-টো ফুলফিল কৰে।

### পদক্ষেপ 4: নেটিভ TCP (`cloudflare:sockets`)

আউটবাউণ্ড TCP-এও একেটা JSPI প্ৰণালী ব্যৱহাৰ কৰে। `src/tcp/tcp.mbt`-ত `host_tcp` ইম্প'ৰ্ট ঘোষণা কৰি প্ৰথম 64টা অক্ষৰ কাটি সাৰাংশ ঘূৰাই দিয়া হয়:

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

`src/worker/tcp.js`-এ Cloudflare Workers-ৰ `connect()` কল কৰি সংযোগ স্থাপন কৰে আৰু ষ্ট্ৰীম ডেটা পঢ়ে-লিখে; প্ৰতিটো ৰিডৰ সৰ্বাধিক আকাৰ `MAX_BYTES = 65536`, আৰু শেষত `finally`-ত socket বন্ধ কৰা হয়:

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

`src/worker/wasm.js`-এ `tcpExchange`-ৰ ওপৰত `try/catch` যোগ কৰিছে; সংযোগৰ ব্যত্যয় ঘটিলে MoonBit-লৈ `"TCP_ERROR: <ত্ৰুটিৰ বিৱৰণ>"` ঘূৰাই দিয়ে।

স্থানীয়ভাৱে চলাবলৈ `workerd`-ক লোকেল লুপবেক আৰু নেটৱৰ্ক অ্যাক্সেছৰ অনুমতি দিব লাগিব। `workerd.capnp`-ত `internet` ছাৰ্ভিচ কনফিগাৰ কৰা হৈছে:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

সংলগ্ন `lib/tcp-server.js`-এ `127.0.0.1:19999`-ত লিছেন কৰে; ডেটা পোৱাৰ পিছত `"echo:" + payload` লিখি ঘূৰাই দিয়ে আৰু সংযোগ বন্ধ কৰে। স্থানীয় স্বতন্ত্ৰ `workerd`-ত `/tcp` পৰীক্ষাৰ সকলো কেছ পাছ হয়; বৰ্তমানৰ পৰীক্ষা অকাউণ্টে Cloudflare-ৰ অনলাইন পৰিৱেশত `connect()` কৰিলে `TCP_ERROR: proxy request failed` ঘূৰাই দিয়ে। সেয়েহে `./dist.js`-এ ডিফ'ল্টত অনলাইন TCP যাচাইটো বাদ দিয়ে; `CF_TEST_TCP=1 ./dist.js` দি ইয়াক জোৰকৈ চলাব পাৰি।

### পদক্ষেপ 5: ভলিউম অপ্টিমাইজেচন (`moon-wasm-opt`)

`lib/build.js`-এ `release` কম্পাইলেৰ পিছত MoonBit টুলচেইনৰ সৈতে থকা `moon-wasm-opt` (Binaryen 125) কল কৰি দ্বিতীয় পৰ্যায়ৰ অপ্টিমাইজেচন কৰে:

| পৰ্যায় | আকাৰ |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB হ্ৰাস, 35.9% কমিছে) |
| Brotli কম্প্ৰেছনৰ পিছত | `1.8 KB` |

ব্যৱহাৰ কৰা কমাণ্ডসমূহ তলত দিয়া হৈছে:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

পেৰামিটাৰসমূহৰ কাৰ্যকাৰিতা তিনিটা গোটত বিভক্ত:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, ৰেফাৰেন্স টাইপ আৰু মাল্টিভেল্যু সমৰ্থন সক্ৰিয় কৰে।
- `-O4 --converge`: সৰ্বোচ্চ স্তৰৰ অপ্টিমাইজেচন কৰি আকাৰ আৰু কমি নোপোৱালৈকে পুনৰাবৃত্তি কৰে।
- `--strip-debug --strip-producers --strip-target-features`: ডিবাগিং তথ্য আৰু ৰানটাইমৰ বাহিৰৰ মেটাডেটা ছেগমেণ্টসমূহ আঁতৰায়।

দুই প্ৰকাৰৰ pass সক্ৰিয় কৰিব নোৱাৰি: `--gto` / `--remove-unused-types` / `--type-merging`-ৰ বাবে `--closed-world` অনুমানৰ প্ৰয়োজন হয়, যিয়ে হোষ্ট `imports` থকা লাইব্ৰেৰী মডিউলসমূহ নষ্ট কৰিব; `--minify-imports`-এ ইম্প'ৰ্টৰ নাম সলনি কৰি `workerd`-ৰ মডিউল আৰু বিল্ট-ইন বাইণ্ডিং চুক্তি নষ্ট কৰিব।

### পদক্ষেপ 6: ৰুটিং, পৰীক্ষা আৰু প্ৰকাশন

#### HTTP ৰুটিং

| পদ্ধতি | পথ | বিৱৰণ |
| --- | --- | --- |
| `GET` | `/` | ৰানটাইম, wasm exports আৰু JSPI সমৰ্থনৰ তথ্য |
| `GET` | `/hello?name=World` | ষ্ট্ৰিংটো MoonBit-লৈ পাঠাই সংযোজিত অভিবাদন ঘূৰাই দিয়ে |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 দৈৰ্ঘ্য, ক'ড পইণ্টৰ সংখ্যা, প্ৰথম অক্ষৰ, প্ৰথম 3টা অক্ষৰ আৰু উল্টা ফলাফল |
| `POST` | `/echo` | অনুৰোধৰ বডি ষ্ট্ৰিংটো যেনেকৈ তেনেকৈ ঘূৰাই দিয়ে (POST নহ'লে `405` ঘূৰাই দিয়ে) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit-এ JSPI-ৰ জৰিয়তে আপষ্ট্ৰীম `UPSTREAM.fetch` কল কৰে |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit-এ JSPI-ৰ জৰিয়তে `cloudflare:sockets` কল কৰে |
| অন্যান্য | অন্যান্য পথ | `404` `{ error: "not_found" }` ঘূৰাই দিয়ে |

#### স্বয়ংক্ৰিয় পৰীক্ষা আৰু প্ৰকাশন

`./test.js`-এ ক্ৰমে তিনিটা পৰ্যায়ৰ যাচাই সম্পন্ন কৰে: বিল্ড কৰি ভলিউম হ্ৰাস যাচাই কৰা, `wasm:js-string`-ৰ 5টা এক্সপ'ৰ্ট আৰু `wasm:js/string-constants`-ৰ কনষ্টেণ্টসমূহ ষ্টেটিকভাৱে পৰীক্ষা কৰা, আৰু `workerd` তথা স্থানীয় TCP echo ছাৰ্ভিচ আৰম্ভ কৰি `lib/cases.js`-ত থকা সকলো HTTP/JSPI/TCP কেছ চলোৱা।

অনলাইন ডিপ্লয়মেণ্ট `./dist.js` আৰু `lib/cloudflare.js`-এ পোনপটীয়াকৈ Cloudflare Workers REST API v4 কল কৰি সম্পন্ন কৰে; `wrangler` ইনষ্টল কৰাৰ প্ৰয়োজন নাই। ডিপ্লয় কৰাৰ আগতে `~/.config/token/cf.js`-ত (অথবা `CF_CONFIG`-ৰ জৰিয়তে নিৰ্দিষ্ট কৰা পথত) `CF_ID` আৰু `CF_TOKEN` এক্সপ'ৰ্ট কৰক:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers সম্পাদনা অনুমোদন থকা API Token";
```

`./dist.js` চলাত, স্ক্ৰিপ্টখনে `.wasm` পুনৰ সংকলন আৰু অনুকূলকৰণ কৰিব, `mooncf-upstream` আৰু `mooncf-app` আপলড কৰি `UPSTREAM` সংযুক্ত কৰিব, দুয়োটাইৰ `workers.dev` সাবডমেইন সক্ৰিয় কৰিব, তাৰ পিছত অনলাইন ঠিকাত `onlineCases` পৰীক্ষা চলাব।

#### সাধাৰণ কমান্ড

| কমান্ড | বিৱৰণ |
| --- | --- |
| `bun install` | নিৰ্ভৰতা স্থাপন (য'ত `workerd` আছে) |
| `./build.js` | নিৰ্মাণ, অনুকূলকৰণ আৰু `.wasm` আৰু Brotli মাপ উৎপন্ন কৰা |
| `./test.js` | নিৰ্মাণ, ষ্টেটিক imports আৰু স্থানীয় ইন্টিগ্ৰেশ্যন টেষ্ট চলাই |
| `./dev.js` | স্থানীয় `workerd` (`127.0.0.1:8787`) আৰু TCP echo সেৱা (`127.0.0.1:19999`) আৰম্ভ কৰা |
| `./dist.js` | Cloudflare-ত প্ৰকাশ আৰু অনলাইন প্ৰমাণ চলাই |
| `CF_TEST_TCP=1 ./dist.js` | প্ৰকাশ কৰি অনলাইন TCP প্ৰমাণ বাধ্যতামূলকভাৱে চলাই |

## পঞ্চ, পৰৱৰ্তী প্ৰণালী

বৰ্তমান প্ৰকল্পত `wasm-gc`, JS String Builtins, JSPI আৰু `cloudflare:sockets` ৰ সহযোগী পদ্ধতি প্ৰমাণিত হৈছে; পৰৱৰ্তী প্ৰণালী এই ভিত্তিত সক্ষমতা স্বতন্ত্ৰ PostgreSQL আৰু Redis ক্লাইেণ্ট লাইব্ৰেৰী হিচাপে সম্প্ৰসাৰিত কৰা:

1. **বাইট-স্ট্ৰিম ট্ৰান্সফাৰ স্তৰ (`mooncf/socket`)**: বৰ্তমান একক টেক্সট অনুৰোধক দীঘল সংযোগৰ বাইনাৰী বাইট-স্ট্ৰিম (`Bytes` / `Uint8Array`) পঢ়া-লিখা ব্ৰিজলৈ পৰিৱৰ্তন কৰা, `secureTransport: "off" | "on" | "starttls"` সমৰ্থন, `socket.startTls()` আপগ্ৰেড আৰু টাইম-আউট প্ৰশাসন।
2. **Redis ক্লাইেণ্ট (`mooncf/redis`)**: খাঁদি MoonBit-ৰে RESP2 / RESP3 স্ট্ৰিমিং বিশ্লেষণ আৰু এনকডিং, `AUTH` / `HELLO`, সাধাৰণ KV/Hash/List/ZSet কমান্ড, Pipeline আৰু `MULTI` / `EXEC` সমৰ্থন।
3. **PostgreSQL ক্লাইেণ্ট (`mooncf/pg`)**: খাঁদি MoonBit-ৰে Wire Protocol v3, `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 প্ৰমাণীকৰণ, Simple/Extended Query প্যাপৰমেটৰাইজড কৱেৰী, লেন্ডেইন আৰু সাধাৰণ প্ৰকাৰৰ ডিক'ডিং।

## ছ, প্ৰামাণিক তথ্য

- [MoonBit অফিচিয়েল ব্ল'গ: JS String Builtins সমৰ্থনৰ বিৱৰণ](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit অফিচিয়েল প্ৰমাণপত্ৰ](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC প্ৰস্তাৱ ভাৰ্লু](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins প্ৰস্তাৱ](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) প্ৰস্তাৱ](https://github.com/WebAssembly/js-promise-integration)
- [V8 অফিচিয়েল ব্ল'গ: WebAssembly JSPI API পৰিচয়](https://v8.dev/blog/jspi)
- [Cloudflare workerd ওপেন-স'ৰছ ভাৰ্লু](https://github.com/cloudflare/workerd)
- [Cloudflare Workers নথি: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers নথি: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf অনলাইন ডেম' ঠিকান](https://mooncf-app.5kk.workers.dev/)
