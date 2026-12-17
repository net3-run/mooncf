# mooncf

MoonBit `wasm-gc` اور آزاد `workerd` پر مبنی اقل عملیاتی منصوبہ۔ حال ہی میں HTTP روٹنگ، JS String Builtins صفر کوپی اسٹرنگز، JSPI اسانکرونیس `fetch` اور `cloudflare:sockets` TCP کنکشنز کامیابی سے چلا دیے گئے؛ آپتیمائزیشن کے بعد `.wasm` سائز 4.0 KB ہے (Brotli کمپرشن کے بعد 1.8 KB)۔

اس بیسن لائن پر مبنی طور پر، منصوبے کا اگلہ مرحلہ Cloudflare `connect()` پر بنایا گیا MoonBit `wasm-gc` کے استعمال کے لیے PostgreSQL (Wire Protocol v3) اور Redis (RESP2 / RESP3) کی نیٹو کنکشن لائبریریوں کی تیاری ہوگی۔

## ایک، پس منظر

Cloudflare Workers اور اس کا اوپن سورس رٹائم `workerd` V8 Isolates پر چلتا ہے، جو اسکرپٹ پیکج کے سائز اور کول اسٹارٹ اپ وقت پر سخت حدود رکھتے ہیں۔ اس ماحول میں غیر JavaScript زبان کی داخلہ دینے کا مسئلہ گزشتہ میں تین بنیادی رکاوٹوں تک محدود تھا:

- **رانی ٹائم سائز**：گارbage کلکشن کے حامل زبانیں (مثلاً Go) عموماً رٹ ٹائم اور GC دونوں کو `.wasm` میں شامل کر لیتی ہیں، جس کی سائز اکثر کئی MB تک پہنچ جاتی ہے؛ Rust کی سائز تو چھوٹی ہے، لیکن بزنس لوگک میں owership اور `wasm-bindgen` گلوز کو ہینڈل کرنا پڑتا ہے۔
- **سٹرنگ انکوڈ/ڈیکوڈ کا خرچ**：رسمی Wasm میں نیٹو سٹرنگ ٹائپ نہیں ہوتا، ہر بار JS اور Wasm کے درمیان سٹرنگ بھیجنے پر لینیئر میموری میں UTF-8 / UTF-16 کنورژن اور میموری کاپی کرنا پڑتا ہے۔
- **اُسنکرنس I/O ایڈاپٹیشن**：ایج لاجک میں `fetch` اور نیٹ ورک کنکشنز پر بھاری انحصار ہوتا ہے، روایتی سینکرنس Wasm براہِ راست JS `Promise` کا انتظار نہیں کر سکتا، اور Asyncify انسٹرمنٹیشن استعمال کرنے سے آؤٹ پٹ سائز مزید بڑھ جاتی ہے۔

MoonBit ت

- **WasmGC**： آبجیکٹس کی ترتیب اور گاربیج کلکشن براہِ راست ہوسٹ V8 انجن کے حوالے کر دی جاتی ہے، اس لیے `.wasm` میں رن ٹائم پیکیج کرنے کی ضرورت نہیں۔
- **JS String Builtins**： `wasm:js-string` اور `wasm:js/string-constants` کے ذریعے MoonBit کے `String` کو براہِ راست V8 میں JS اسٹرنگ آبجیکٹس سے مطابقت دلائی جاتی ہے، جس سے پیرامیٹرز اور واپسی قدریں بغیر کاپی کے منتقل ہوتی ہیں۔
- **JSPI（JavaScript Promise Integration）**： `WebAssembly.Suspending` اور `WebAssembly.promising` کے ذریعے V8، Wasm کال اسٹیک کو معطل اور بحال کرتا ہے، جس سے MoonBit عام متناظر انداز میں ہوسٹ کے غیر متناظر API کو کال کر سکتا ہے۔

ابتدائی دور میں `workerd` جب اسٹیٹک `.wasm` ماڈیولز لوڈ کرتا تھا تو JS String Builtins کے لیے درکار کمپائلر آپشنز منتقل نہیں کرتا تھا، جس کے باعث `wasm:js-string` والے ماڈیولز کی انسٹنسی ایشن ناکام ہو جاتی تھی۔ `workerd` کے نئے ورژن（اس مضمون میں تصدیق شدہ ورژن `workerd@1.20261216.1` / V8 `16.0.141.12`）میں `wasm_esm_integration_builtins` مطابقتی فلیگ شامل کیا گیا ہے، جبکہ JSPI بھی بطور قدرتی سہولت فراہم کی گئی ہے، جس سے یہ مجموعہ مقامی اور آن لائن دونوں ماحولوں میں مکمل طور پر چل سکتا ہے۔

## دوم، اہداف

1. ایک ایسا کم از کم انجینئرنگ ٹیمپلیٹ فراہم کرنا جسے براہِ راست الگ کیا جا سکتا ہے اور دوبارہ استعمال کیا جا سکتا ہے، جس میں MoonBit کا `wasm-gc` + `workerd` شامل ہو۔
2. `JS String Builtins` کی ASCII، چینی اور ایموجی پروکسی پیئرنگ پر بغیر کاپی کے باہمی رابطے کی تصدیق کرنا۔
3. JSPI کے ذریعے غیر متناظر `fetch` اور `cloudflare:sockets` کے آؤٹ باؤنڈ TCP کنکشن کے درمیان ربط قائم کرنے کی تصدیق کرنا۔
4. `moon-wasm-opt` کے حجم کم کرنے والے پیرامیٹرز، مقامی خودکار ٹیسٹنگ اور Cloudflare API ریلیز اسکریپٹ فراہم کرنا، تاکہ آئندہ PostgreSQL / Redis کنکشن لائبریریوں کو پیکیج کرنے کے لیے مضبوط بنیاد رکھی جا سکے۔

## سوم، ساخت اور ٹول چین

### کال کے تعلقات

```mermaid
flowchart TD
    Client["HTTP کلائنٹ (curl / براؤزر)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP روٹنگ"]
        WasmJS["src/worker/wasm.js — JSPI پیکیجنگ (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM سروس بائنڈنگ"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"برآمد کردہ فنکشن کال کریں"| WasmJS
        WasmJS <-->|"بغیر کاپی کے String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI معطلی/بحالی)"| Upstream
        Wasm -.->|"env.tcp (JSPI معطلی/بحالی)"| TcpJS
    end

    TcpJS -->|"connect() آؤٹ باؤنڈ TCP"| TcpSrv["TCP سروس (127.0.0.1:19999 / عومی نیٹ ورک)"]
```

`index.js` درخواستیں وصول کرنے اور روٹس تقسیم کرنے کا ذمہ دار ہے، `wasm.js` `.wasm` کو انسٹینشی ایٹ کرنے اور JSPI کے ذریعے ایسنک صلاحیتوں کو جوڑنے کا ذمہ دار ہے، اسٹرنگ پروسیسنگ اور نتائج کی تیاری `_build/mooncf.wasm` میں انجام پاتی ہے۔

### ڈائریکٹری فہرست

**MoonBit کا ماخذ کوڈ (`src/`)**

- `src/moon.pkg`：روٹ پیکج کنفیگریشن، `foreign_library` قسم اور `wasm-gc` لنکینگ آپشنز کا اعلان
- `src/app.mbt`：`hello` / `analyze` / `fetch_summary` / `tcp_exchange` ایکسپورٹ کرتا ہے
- `src/text/`：`text.mbt` اور `moon.pkg`، اسٹرنگ جوڑنا اور Unicode تجزیہ
- `src/fetch/`：`fetch.mbt` اور `moon.pkg`، `env.fetch` درآمد کرتا ہے اور جواب کا خلاصہ واپس کرتا ہے
- `src/tcp/`: `tcp.mbt` اور `moon.pkg`، `env.tcp` امپورٹ کرکے TCP جواب کا خلاصہ واپس کرتا ہے

**ورکر ہوسٹ تہہ (`src/worker/`)**

- `src/worker/index.js`: `workerd` کا انٹری پوائنٹ اور HTTP روٹنگ
- `src/worker/wasm.js`: Wasm کو انسٹینسی ایٹ کرتا ہے اور JSPI سے `fetch` / `tcp` کو وراپ کرتا ہے
- `src/worker/tcp.js`: `cloudflare:sockets` کے `connect()` سے پڑھنے اور لکھنے کی عمل درآمد
- `src/worker/upstream.js`: `scheduler.wait()` کی تاخیر والا اپ اسٹریم ورکر

**ترتیبات اور اسکرپٹس (روٹ ڈائریکٹری اور `lib/`)**

- `workerd.capnp`: مقامی خودمختار `workerd` ترتیب
- `moon.mod`، `package.json`: MoonBit ماڈیول اور Bun انحصارات کی فہرست
- `build.js` / `lib/build.js`: MoonBit کا کمپائل، `moon-wasm-opt` کمپریشن اور Brotli حجم کی شماریات
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: سٹیک imports کی جانچ اور `workerd` انٹیگریشن ٹیسٹ
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: مقامی `workerd` اور TCP echo سروس شروع کرنا
- `dist.js` / `lib/cloudflare.js`: Cloudflare API کے ذریعے ورکر اپ لوڈ کرنا اور آن لائن تصدیق کرنا

### ٹول چین کے ورژنز

| ٹ
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## چار، قدم بہ قدم عملی آغاز

### قدم 1: پہلے اسے چلا دیں

انحصاری اجزاء انسٹال کرنے کے بعد `./test.js` چلائیں اور تصدیق کریں کہ مقامی MoonBit، Bun اور `workerd` سب باقاعدگی سے باہم معاون کر سکتے ہیں:

```sh
bun install
./test.js
```

ٹیسٹ کامیاب ہونے پر آؤٹ پٹ درج ذیل ہوگا:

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

اگر ہر روٹ کو دستی طور پر طلب کرنا ہو تو مقامی سروس شروع کرنے کے لیے `./dev.js` چلا سکتے ہیں۔ یہ اسکرپٹ بیک وقت `127.0.0.1:8787` (HTTP) اور `127.0.0.1:19999` (TCP echo) کی نگرانی کرے گا:

```sh
./dev.js
```

اس کے بعد انٹرفیس کی تصدیق کے لیے `curl` استعمال کر سکتے ہیں:

```sh
# رن ٹائم، درآمد شدہ فنکشنز اور JSPI کی حمایت کی حیثیت
curl http://127.0.0.1:8787/

# چینی پیرامیٹر بھیجیں، سلامی اسٹرنگ واپس کریں
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII، چینی اور Emoji ملا کر بنائی گئی اسٹرنگ کا تجزیہ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST کے ذریعے کثیر سطری متن کا رفت و آمد
curl -X POST --data-binary 'line1
ہیلو 👋' http://127.0.0.1:8787/echo

# JSPI کے ذریعے اپ اسٹریم تاخیر والے انٹرفیس کو غیر متزامن طور پر طلب کریں
curl 'http://127.0.0.1:8787/fetch'

# JSPI اور connect() کے ذریعے مقامی پورٹ 19999 کی TCP echo سروس کو طلب کریں
curl 'http://127.0.0.1:8787/tcp'

# TCP کے ذریعے example.com:80 کو خام HTTP/1.0 درخواست بھیجیں
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

ریپو کا کوڈ بھی <https://mooncf-app.5kk.workers.dev/> پر نشر کر دیا گیا ہے۔ اوپر دیے گئے احکامات میں `http://127.0.0.1:8787` کو آن لائن پتے سے بدل کر براہِ راست رسائی حاصل کی جا سکتی ہے (آن لائن TCP کی پابندیوں کے لیے قدم 4 دیکھیں)۔

### قدم 2: اسٹرنگ کا زیرو کوپی (JS String Builtins)

JS String Builtins کے بغیر، JS اور Wasm کے درمیان اسٹرنگز کے تبادلے کے لیے لینیئر میموری میں انکوڈنگ تبدیلی اور نقل درکار ہوتی ہے۔ اس خصوصیت فعال ہونے کے بعد MoonBit کی `String` براہِ راست V8 کی اصلی JS اسٹرنگ ریفرنس سے مطابقت رکھتی ہے، اور فنکشن آرگومنٹس، ریٹرن ویلیوز اور اسٹرنگز کے جوڑ میں اب لینیئر میموری کی نقل نہیں ہوتی۔

روٹ پیکج کی کنفیگریشن فائل `src/moon.pkg` درج ذیل ہے:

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

`foreign_library` ظاہر کرتا ہے کہ روٹ پیکج کو میزبان کے کال کرنے کے لیے لائبریری ماڈیول کے طور پر کمپائل کیا جاتا ہے۔ ذیلی پیکجز `src/text/moon.pkg`، `src/fetch/moon.pkg` اور `src/tcp/moon.pkg` کو `pkgtype(kind: "library")` کے طور پر بیان کیا گیا ہے اور انہیں یکساں `wasm-gc` لنک آپشنز کے ساتھ ترتیب دیا گیا ہے۔

`src/app.mbt` میں `#export_name(...)` کے ذریعے انٹری فنکشن درآمد کیا گیا ہے، جبکہ `src/text/text.mbt` براہِ راست معیاری اسٹرنگ میتھڈز استعمال کرتا ہے:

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

جب `"Hello 世界 👋"` بھیجا جائے تو `/analyze` یہ واپس کرتا ہے: `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`۔ Emoji `👋`، UTF-16 کے 2 کوڈ یونٹس پر مشتمل ہے، اس لیے `length()` کی قدر `11` ہے، جبکہ Unicode کوڈ پوائنٹس کے حساب سے `char_length()` کی قدر `10` ہے؛ `rev()` بھی پروکسی جوڑی کو خراب نہیں کرتا۔

میزبان جانب کو `workerd.capnp` میں مطابقت کا فلیگ لازماً فعال کرنا ہوگا:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

اگر یہ فلیگ موجود نہ ہو تو `workerd`، `wasm:js-string` کو عام import سمجھ کر تلاش کرے گا، جس سے انسٹینسی ایشن ناکام ہو جائے گی۔

`lib/wasm.js` کے ذریعے `_build/mooncf.wasm` کو پارس کرنے سے تمام اسٹیٹک imports دیکھے جا سکتے ہیں:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 اسٹرنگ مستقلات global
```

جبکہ `workerd` رن ٹائم پر `GET /` تک رسائی حاصل کرنے پر `WebAssembly.Module.imports()` صرف `env` واپس کرے گا، کیونکہ builtins اور اسٹرنگ مستقلات embedder کی جانب سے براہِ راست فراہم کر دیے جاتے ہیں۔

### قدم 3: غیر متزامن `fetch` (JSPI)

`moonbitlang/core/async` میں فی الحال `wasm-gc` ایونٹ لوپ کا نفاذ موجود نہیں، اس لیے براہِ راست `@async.sleep` کال کرنے پر `sleep() is unimplemented on WASM backend` کی غلطی آتی ہے۔ یہ منصوبہ غیر متزامن I/O تک رسائی کے لیے JSPI استعمال کرتا ہے: MoonBit جانب پر فنکشنز کو متزامن انداز میں لکھا جاتا رہتا ہے، جبکہ انتظار کے دوران V8، Wasm کی کال اسٹیک کو معطل اور بحال کرتا ہے۔

پہلے `src/fetch/fetch.mbt` میں ہم وقت سائن کے مطابق میزبان امپورٹ فنکشن `env.fetch` کا اعلان کریں:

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

اس کے بعد `src/worker/wasm.js` کے دونوں جانب JSPI پیکیجنگ مکمل کریں: ایسنگنوس امپورٹس کو `WebAssembly.Suspending` سے پیکیج کریں، اور ایسنگنوس انٹری پوائنٹس کو `WebAssembly.promising` کے ذریعے `Promise` واپس کرنے والے فنکشن کے طور پر ایکسپورٹ کریں:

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

سسپنشن اور بحالی کے عمل کی تصدیق کے لیے، `src/worker/upstream.js` میں `await scheduler.wait(ms)` استعمال کرکے حقیقی ایسنگنوس تاخیر پیدا کی جاتی ہے:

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

جب `/fetch?path=/delay?ms=300&text=...` کا درخواست بھیجا جاتا ہے، تو V8، `fetchSummary` کے ذریعے Wasm میں داخل ہوتا ہے، `host_fetch` کال کرتے ہوئے `Suspending` امپورٹ پر پہنچ کر موجودہ اسٹیک فريم کو سسپنڈ کر دیتا ہے؛ جب `upstream.js` کا جواب واپس آتا ہے، تو V8 اسٹیک فريم کو بحال کرتا ہے، `summarize` کی عمل درآمد جاری رکھتا ہے اور بالآخر `Promise` کو پورا کرتا ہے۔

### مرحلہ 4: نیٹو TCP (`cloudflare:sockets`)

آؤٹ باؤنڈ TCP بھی اسی JSPI میکانزم کا استعمال کرتا ہے۔ `src/tcp/tcp.mbt` میں `host_tcp` امپورٹ کا اعلان کیا جاتا ہے اور پہلے 64 حروف کا خلاصہ واپس کیا جاتا ہے:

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

`src/worker/tcp.js`، Cloudflare Workers کے `connect()` کو کال کرکے کنکشن قائم کرتا ہے اور اسٹریم ڈیٹا پڑھتا اور لکھتا ہے؛ ہر بار پڑھنے کی زیادہ سے زیادہ حد `MAX_BYTES = 65536` ہے، اور اختتام پر `finally` بلاک میں socket بند کیا جاتا ہے:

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

`src/worker/wasm.js` میں `tcpExchange` کے گرد `try/catch` شامل کیا گیا ہے؛ کنکشن میں کوئی استثنا پیش آنے پر MoonBit کو `"TCP_ERROR: <خطا کا پیغام>"` واپس کیا جاتا ہے۔

مقامی طور پر چلانے کے لیے `workerd` کو مقامی لوپ بیک اور نیٹ ورک تک رسائی کی اجازت دینا ضروری ہے۔ `workerd.capnp` میں `internet` سروس کی ترتیب دی گئی ہے:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

اس کے ساتھ `lib/tcp-server.js`، `127.0.0.1:19999` پر لیسن کرتا ہے؛ ڈیٹا موصول ہونے پر `"echo:" + payload` واپس لکھتا اور کنکشن بند کر دیتا ہے۔ مقامی الگ `workerd` کے تحت `/tcp` کے تمام ٹیسٹ کامیاب ہوتے ہیں؛ تاہم موجودہ ٹیسٹ اکاؤنٹ Cloudflare کے آن لائن ماحول میں `connect()` چلانے پر `TCP_ERROR: proxy request failed` واپس کرتا ہے، اس لیے `./dist.js` بطور ڈیفالٹ آن لائن TCP تصدیق کو چھوڑ دیتا ہے۔ اسے `CF_TEST_TCP=1 ./dist.js` کے ذریعے لازماً چلایا جا سکتا ہے۔

### مرحلہ 5: حجم کی بہتری (`moon-wasm-opt`)

`lib/build.js`، `release` کمپائلیشن کے بعد MoonBit ٹول چین کے ساتھ شامل `moon-wasm-opt` (Binaryen 125) کو کال کرکے ثانوی بہتری انجام دیتا ہے:

| مرحلہ | حجم |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB کمی، 35.9% تنزّل) |
| Brotli کمپریشن کے بعد | `1.8 KB` |

استعمال ہونے والے کمانڈز درج ذیل ہیں:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

پیرامیٹرز کو تین گروہوں میں تقسیم کیا گیا ہے:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC، ریفرنس ٹائپس اور کثیر-قدر واپسی کی حمایت فعال کرتے ہیں۔
- `-O4 --converge`: اعلیٰ ترین سطح کی بہتری اور حجم کے مزید تبدیل نہ ہونے تک تکرار کرتے ہیں۔
- `--strip-debug --strip-producers --strip-target-features`: ڈیبگنگ معلومات اور غیر رن ٹائم میٹا ڈیٹا سیکشنز ہٹاتے ہیں۔

دو اقسام کے پاسز فعال نہیں کیے جا سکتے: `--gto` / `--remove-unused-types` / `--type-merging` کے لیے `--closed-world` مفروضہ درکار ہے، جو میزبان `imports` رکھنے والے لائبریری ماڈیولز کو خراب کر دے گا؛ `--minify-imports` امپورٹ نامز تبدیل کر دیتا ہے، جس سے `workerd` کے ماڈیولز اور بلٹ اِن بائنڈنگ کے معاہدے خراب ہو جاتے ہیں۔

### مرحلہ 6: روٹنگ، ٹیسٹنگ اور ریلیز

#### HTTP روٹنگ

| طریقہ | پاتھ | وضاحت |
| --- | --- | --- |
| `GET` | `/` | رن ٹائم، Wasm ایکسپورٹس اور JSPI حمایت کی معلومات |
| `GET` | `/hello?name=World` | اسٹرنگ کو MoonBit میں منتقل کرکے سلامی جوڑی جاتی ہے اور جواب واپس کیا جاتا ہے |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 لمبائی، یونی کوڈ پوائنٹس کی تعداد، پہلا حرف، پہلے 3 حروف، اور الٹا نتیجہ |
| `POST` | `/echo` | درخواست باڈی کی اسٹرنگ کو جوں کا توں واپس کرتا ہے (غیر POST پر `405` واپس کرتا ہے) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit، JSPI کے ذریعے اپ اسٹریم `UPSTREAM.fetch` کو کال کرتا ہے |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit، JSPI کے ذریعے `cloudflare:sockets` کو کال کرتا ہے |
| دیگر | دیگر پاتھز | `404` `{ error: "not_found" }` واپس کرتا ہے |

#### خودکار ٹیسٹنگ اور ریلیز

`./test.js` ترتیب وار تین تصدیقی مراحل انجام دیتا ہے: حجم میں کمی کی تعمیر اور تصدیق، `wasm:js-string` کے 5 ایکسپورٹس اور `wasm:js/string-constants` کے مستقلات کی جامد جانچ، نیز `workerd` اور مقامی TCP ایکو سروس کو شروع کرکے `lib/cases.js` میں موجود تمام HTTP/JSPI/TCP کیسز کو چلانا۔

آن لائن ڈیپلائمنٹ `./dist.js` اور `lib/cloudflare.js` کے ذریعے براہِ راست Cloudflare Workers REST API v4 کو کال کرکے مکمل ہوتا ہے؛ `wrangler` انسٹال کرنے کی ضرورت نہیں۔ ڈیپلائمنٹ سے پہلے `~/.config/token/cf.js` میں (یا `CF_CONFIG` کے ذریعے مقرر کردہ پاتھ پر) `CF_ID` اور `CF_TOKEN` ایکسپورٹ کریں:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers کی ترمیم کی اجازت رکھنے والا API Token";
```

`./dist.js` چلانے کے بعد، اسکرپٹ دوبارہ `.wasm` کو کمپائل اور آپٹیمائز کرے گا، `mooncf-upstream` اور `mooncf-app` اپ لوڈ کرے گا اور انہیں `UPSTREAM` سے منسلک کرے گا، دونوں کے لیے `workers.dev` سب ڈومینز فعال کرے گا، اور پھر آن لائن پتوں پر `onlineCases` کی جانچ کرے گا۔

#### عام طور پر استعمال ہونے والے کمانڈز

| کمانڈ | وضاحت |
| --- | --- |
| `bun install` | انحصارات انسٹال کریں (جس میں `workerd` شامل ہے) |
| `./build.js` | `.wasm` اور Brotli سائز بنائیں، آپٹیمائز کریں اور آؤٹ پٹ کریں |
| `./test.js` | بلڈ، اسٹاتک imports اور مقامی انٹیگریشن ٹیسٹس چلائیں |
| `./dev.js` | مقامی `workerd` (`127.0.0.1:8787`) اور TCP echo سروس (`127.0.0.1:19999`) شروع کریں |
| `./dist.js` | Cloudflare پر نشر کریں اور آن لائن تصدیق چلائیں |
| `CF_TEST_TCP=1 ./dist.js` | نشر کریں اور آن لائن TCP جانچ لازماً چلائیں |

## پانچ، اگلا منصوبہ

موجودہ منصوبے میں `wasm-gc`، JS String Builtins، JSPI اور `cloudflare:sockets` کے باہمی تعاون کے طریقے پہلے ہی تصدیق ہو چکے ہیں۔ آئندہ اس بنیاد پر صلاحیتوں کو توسیع دے کر الگ PostgreSQL اور Redis کلائنٹ لائبریریز بنانے کا منصوبہ ہے:

1. **بائٹ اسٹریم ٹرانسفر لیئر (`mooncf/socket`)**: موجودہ ایک بارہ متن درخواست کو طویل کنکشن والے بائنری بائٹ اسٹریم (`Bytes` / `Uint8Array`) ریڈ/رائٹ بریج میں تبدیل کریں، تاکہ `secureTransport: "off" | "on" | "starttls"`، `socket.startTls()` اپ گریڈ اور ٹائم آؤٹ مینجمنٹ کی حمایت ہو۔
2. **Redis کلائنٹ (`mooncf/redis`)**: خالص MoonBit کے ذریعے RESP2 / RESP3 اسٹریم پارسنگ اور انکوڈنگ نافذ کریں، اور `AUTH` / `HELLO`، عام KV/Hash/List/ZSet کمانڈز، Pipeline اور `MULTI` / `EXEC` کی حمایت کریں۔
3. **PostgreSQL کلائنٹ (`mooncf/pg`)**: خالص MoonBit کے ذریعے Wire Protocol v3 نافذ کریں، جس میں `SSLRequest`، `StartupMessage`، Cleartext / MD5 / SCRAM-SHA-256 تصدیق، Simple/Extended Query پیرامیٹر شدہ کیری، ٹرانزیکشنز اور عام اقسام کی ڈیکوڈنگ شامل ہیں۔

## چھ، حوالہ جات

- [MoonBit کی باضابطہ بلاگ: JS String Builtins کی حمایت کی وضاحت](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit کی باضابطہ دستاویزات](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC تجویز کا ریپوٹری](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins تجویز](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) تجویز](https://github.com/WebAssembly/js-promise-integration)
- [V8 کی باضابطہ بلاگ: WebAssembly JSPI API کا تعارف](https://v8.dev/blog/jspi)
- [Cloudflare workerd کا اوپن سورس ریپوٹری](https://github.com/cloudflare/workerd)
- [Cloudflare Workers کی دستاویزات: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers کی دستاویزات: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf کا آن لائن ڈیمو پتا](https://mooncf-app.5kk.workers.dev/)
