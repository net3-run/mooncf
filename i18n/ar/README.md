# mooncf

مشروع تطبيق عملي بأقل حد لـ MoonBit `wasm-gc` مع `workerd` مستقل. حاليًا يعمل توجيه HTTP وسلاسل JS String Builtins بدون نسخ وJSPI غير المتزامنة لـ `fetch` واتصالات TCP عبر `cloudflare:sockets`، وبعد التحسين يبلغ حجم `.wasm` 4.0 KB (1.8 KB بعد ضغط Brotli).

على أساس هذا الأساس، سيقوم المشروع في الخطوة القادمة بتغليف مكتبات اتصال أصلية لـ PostgreSQL (بروتوكول السلك v3) وRedis (RESP2 / RESP3) مخصصة لمoonBit `wasm-gc` بناءً على `connect()` من Cloudflare.

## ١. الخلفية

تعمل Cloudflare Workers وبيئة تشغيلها المفتوحة المصدر `workerd` على V8 Isolates مع قيود صارمة على حجم حزم السكربتات وزمن البدء البارد. إدخال لغات غير JavaScript في هذا البيئة كان يعوقه سابقًا ثلاثة عوائق رئيسية:

- **حجم بيئة التشغيل**: لغات الجمع التلقائي (مثل Go) تتطلب عادةً تضمين بيئة التشغيل وGC في `.wasm` ويصل حجمها غالبًا إلى عدة MB؛ Rust أصغر حجمًا لكن منطق الأعمال يتطلب معالجة الملكية ولغة الربط `wasm-bindgen`.
- **تكلفة ترميز وفكّ ترميز السلاسل**: Wasm التقليدي لا يملك نوعًا أصليًا للسلاسل، وكل انتقال سلسلة بين JS وWasm يتطلب تحويل UTF-8 / UTF-16 ونسخًا للذاكرة في الذاكرة الخطية.
- **تكييف I/O غير المتزامن**: منطق الحافة يعتمد بشدة على `fetch` واتصالات الشبكة، وWasm المتزامن التقليدي لا يمكنه انتظار JS `Promise` مباشرةً، والانتقال إلى ترميز Asyncify سيزيد حجم الناتج.

يحل MoonBit مع ثلاث ميزات WebAssembly هذه الفئات الثلاث من المشكلات في آنٍ واحد:

- **WasmGC**: تُعهد تخطيط الكائنات وجمع النفايات مباشرةً إلى محرك V8 المضيف دون الحاجة لتضمين بيئة التشغيل في `.wasm`.
- **JS String Builtins**: من خلال `wasm:js-string` و`wasm:js/string-constants`، يتوافق MoonBit `String` مباشرةً مع كائنات السلاسل JS في V8 مما يتيح تمرير المعاملات والعائدات بدون نسخ.
- **JSPI (تكامل وعود JavaScript)**: من خلال `WebAssembly.Suspending` و`WebAssembly.promising`، يوقف V8 ويستأنف مكدس استدعاءات Wasm مما يتيح لمستخدمي MoonBit استدعاء واجهات API غير المتزامنة للمضيف باستخدام صياغة متزامنة عادية.

النسخ المبكرة من `workerd` لم تكن تمرر خيارات الترجمة المطلوبة لـ JS String Builtins عند تحميل وحدات `.wasm` الثابتة مما أدى إلى فشل استنساخ الوحدات التي تحتوي على `wasm:js-string`. النسخة الجديدة من `workerd` (النسخة المُثبتة في هذا المقال `workerd@1.20261216.1` / V8 `16.0.141.12`) أضافت علم التوافق `wasm_esm_integration_builtins` وتوفّر JSPI بشكلٍ أصلي مما يتيح لهذا الدمج العمل بالكامل محليًا وعبر الإنترنت.

## ٢. الأهداف

1. تقديم قالب مشروع أدنى قابل للتفكيك وإعادة الاستخدام لمجموعة MoonBit `wasm-gc` + `workerd`.
2. التحقق من التوافق بدون نسخ لـ `JS String Builtins` عبر ASCII والمواد الصينية وأزواج البديل (Surrogate Pairs) لـ Emoji.
3. التحقق من جسر غير المتزامن لـ `fetch` واتصالات TCP الصادرة عبر `cloudflare:sockets` باستخدام JSPI.
4. تقديم معلمات تقليم حجم `moon-wasm-opt` واختبارات آلية محلية وسكربتات نشر عبر Cloudflare API لإعداد الأساس لتغليف مكتبات اتصال PostgreSQL / Redis لاحقًا.

## ٣. البنية وأدوات السلسلة

### علاقات الاستدعاء

```mermaid
flowchart TD
    Client["HTTP Client (curl / المتصفح)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — توجيه HTTP"]
        WasmJS["src/worker/wasm.js — تغليف JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — ربط خدمة UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"استدعاء الدوال المصدَّرة"| WasmJS
        WasmJS <-->|"سلاسل بدون نسخ (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (إيقاف/استئناف JSPI)"| Upstream
        Wasm -.->|"env.tcp (إيقاف/استئناف JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP صادر"| TcpSrv["خدمة TCP (127.0.0.1:19999 / الإنترنت العام)"]
```

`index.js` مسؤول عن استقبال الطلبات وتوجيه المسارات، و`wasm.js` مسؤول عن استنساخ `.wasm` وجسر قدرات غير المتزامنة عبر JSPI، ومعالجة السلاسل وتجميع النتائج تعمل في `_build/mooncf.wasm`.

### قائمة المجلدات

**كود مصدر MoonBit (`src/`)**

- `src/moon.pkg`: إعدادات الحزمة الجذرية تُعلن عن أنواع `foreign_library` وخيارات ربط `wasm-gc`
- `src/app.mbt`: تصدّر `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` و`moon.pkg`، تجميع السلاسل وتحليل Unicode
- `src/fetch/`: `fetch.mbt` و`moon.pkg`، تستورد `env.fetch` وتعيد ملخص الاستجابة
- `src/tcp/`: `tcp.mbt` و`moon.pkg`، يستورد `env.tcp` ويعيد ملخّص استجابة TCP

**طبقة مضيف Worker** (`src/worker/`)

- `src/worker/index.js`: نقطة دخول `workerd` ومسارات HTTP
- `src/worker/wasm.js`: إنشاء مُثيل wasm وتغليف `fetch` / `tcp` عبر JSPI
- `src/worker/tcp.js`: تنفيذ القراءة والكتابة عبر `connect()` في `cloudflare:sockets`
- `src/worker/upstream.js`: Worker المنصّة العليا مع تأخير عبر `scheduler.wait()`

**التكوين والمُخطَّطات (المجلّد الجذري و`lib/`)**

- `workerd.capnp`: إعداد `workerd` محلي مستقل
- `moon.mod`، `package.json`: قائمة وحدات MoonBit وتبعيات Bun
- `build.js` / `lib/build.js`: تجميع MoonBit وضغط `moon-wasm-opt` وإحصاءات حجم Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: فحص الاستيرادات الثابتة واختبارات التكامل مع `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: تشغيل `workerd` محليًا وخدمة TCP echo
- `dist.js` / `lib/cloudflare.js`: رفع Worker عبر واجهة Cloudflare API والتحقق منه على الخادم

### إصدارات سلسلة الأدوات

| الأداة | الإصدار |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## رابعًا: خطوة بخطوة

### الخطوة 1: ابدأ التشغيل أولًا

بعد تثبيت التبعيات، شغّل `./test.js` للتأكّد من أنّ MoonBit وBun و`workerd` تعمل معًا بشكل صحيح على جهازك:

```sh
bun install
./test.js
```

بعد اجتياز الاختبار، يكون الإخراج كالتالي:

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

لطلب المسارات يدويًا، شغّل `./dev.js` لإطلاق الخدمة المحلية. يستمع هذا المُخطَّط إلى `127.0.0.1:8787` (HTTP) و`127.0.0.1:19999` (TCP echo) في الوقت نفسه:

```sh
./dev.js
```

ثمّ يمكنك استخدام `curl` للتحقّق من الواجهات:

```sh
# حالة وقت التشغيل والدوال المُصدَّرة ودعم JSPI
curl http://127.0.0.1:8787/

# تمرير معامل بالصينية وإرجاع نص تحيّة
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# تحليل نص يجمع بين ASCII والصينية ورموز الإيموجي
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# إرسال نص متعدّد الأسطر عبر POST واستلامه
curl -X POST --data-binary 'line1
مرحبا 👋' http://127.0.0.1:8787/echo

# طلب واجهة المنصّة العليا المتأخّرة بشكل غير متزامن عبر JSPI
curl 'http://127.0.0.1:8787/fetch'

# طلب خدمة TCP echo المحلية على المنفذ 19999 عبر JSPI وconnect()
curl 'http://127.0.0.1:8787/tcp'

# إرسال طلب HTTP/1.0 خام عبر TCP إلى example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

تم نشر كود المستودع أيضًا على <https://mooncf-app.5kk.workers.dev/>، استبدل `http://127.0.0.1:8787` في الأوامر أعلاه بالعنوان الفعلي للوصول المباشر (تقييدات TCP على الخادم في الخطوة 4).

### الخطوة 2: انتقال السلاسل بدون نسخ (JS String Builtins)

عند غياب JS String Builtins، يتطلب تبادل السلاسل بين JS وWasm تحويل الترميز والنسخ عبر الذاكرة الخطية. بعد تفعيل هذه الميزة، يتوافق `String` في MoonBit مباشرةً مع مرجع سلسلة JS الأصلية في V8، فلا تُنسخ الذاكرة الخطية بعد ذلك في تمرير المعاملات أو الإرجاع أو تجميع السلاسل.

ملف تكوين الحزمة الجذرية `src/moon.pkg` كالتالي:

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

`foreign_library` تعني أنّ الحزمة الجذرية تُجمَّع كوحدة مكتبة يُدعى عليها من المضيف. الحزم الفرعية `src/text/moon.pkg` و`src/fetch/moon.pkg` و`src/tcp/moon.pkg` مُصرَّحة بـ`pkgtype(kind: "library")` مع خيارات ربط `wasm-gc` متطابقة.

يستخدم `src/app.mbt` `#export_name(...)` لتصدير دالة المدخل، بينما يستدعي `src/text/text.mbt` طرق السلاسل القياسية مباشرةً:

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

عند تمرير `"Hello 世界 👋"`، يُرجع `/analyze` القيمة `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. يُشغل الإيموجي `👋` وحدتين من وحدات UTF-16، لذا `length()` تساوي `11`، و`char_length()` المُعدَّدة برقم نقاط Unicode تساوي `10`، و`rev()` لن تُفكّك أزواج الوكلاء البديلة.

يجب على جانب المضيف تفعيل علم التوافق في `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

عند غياب هذا العلم، سيعامل `workerd` الرمز `wasm:js-string` كاستيراد عادي، مما يُفشل إنشاء المُثيل.

باستخدام `lib/wasm.js` لتحليل `_build/mooncf.wasm` يمكن رؤية جميع الاستيرادات الثابتة:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 متغيّرًا عامًا من ثوابت السلاسل
```

وعند الوصول إلى `GET /` في وقت تشغيل `workerd`، يُرجع `WebAssembly.Module.imports()` فقط `env`، لأنّ builtins وثوابت السلاسل تُوفَّر مباشرةً من المُضمِّن.

### الخطوة 3: `fetch` غير المتزامن (JSPI)

لا يوجد حاليًا في `moonbitlang/core/async` تنفيذ لحلقة أحداث `wasm-gc`، والاستدعاء المباشر لـ`@async.sleep` يُطلق خطأ `sleep() is unimplemented on WASM backend`. يعتمد هذا المشروع على JSPI لربط المدخلات/المخرجات غير المتزامنة: يبقى جانب MoonBit بأسلوب دوال متزامنة، بينما تُوقف V8 وتُستأنف مكدّس استدعاء Wasm أثناء الانتظار.

أولًا، صرّح في `src/fetch/fetch.mbt` عن دالة الاستيراد المضيفة `env.fetch` وفقًا لتوقيع المتزامن:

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

ثم جهّز تغليف JSPI على جانبي `src/worker/wasm.js`: غلّف الاستيراد غير المتزامن باستخدام `WebAssembly.Suspending`، وصدّر نقطة الدخول غير المتزامنة باستخدام `WebAssembly.promising` كدالة تُرجع `Promise`:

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

للتحقق من عمليتي التعليق والاستئناف، يستخدم `src/worker/upstream.js` تعبير `await scheduler.wait(ms)` لإنشاء تأخير غير متزامن فعلي:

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

عند طلب `/fetch?path=/delay?ms=300&text=...`، يدخل V8 إلى Wasm عبر `fetchSummary`، ويستدعي `host_fetch` الذي يُصيب استيراد `Suspending` فتُعلَّق إطار المكدس الحالي؛ وعند عودته من استجابة `upstream.js`، يستأنف V8 إطار المكدس ويواصل تنفيذ `summarize` ثم يفي بـ `Promise` في النهاية.

### الخطوة 4: TCP أصلي (`cloudflare:sockets`)

تُعيد اتصالات TCP الصادرة استخدام آلية JSPI نفسها. يُصرّح `src/tcp/tcp.mbt` عن استيراد `host_tcp`، ويقتطف أول 64 حرفًا ويُرجع الملخص:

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

يستدعي `src/worker/tcp.js` دالة `connect()` في Cloudflare Workers لإنشاء الاتصال وقراءة البيانات وكتابتها في التدفق، بحدّ أقصى للقراءة الواحدة `MAX_BYTES = 65536`، ويُغلق المقبس في كتلة `finally` عند الانتهاء:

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

يُحيط `src/worker/wasm.js` دالة `tcpExchange` بكتلة `try/catch`، وعند حدوث استثناء في الاتصال يُرجع إلى MoonBit القيمة `"TCP_ERROR: <رسالة الخطأ>"`.

يتطلب التشغيل محليًا السماح لـ `workerd` بالوصول إلى حلقة الوصل المحلية والشبكة. تُهيّئ `workerd.capnp` خدمة `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

يستمع الملف المصاحب `lib/tcp-server.js` إلى `127.0.0.1:19999`، وعند استلام البيانات يُعيد `"echo:" + payload` ثم يُغلق الاتصال. في بيئة `workerd` المحلية المستقلة تجتاز جميع اختبارات `/tcp`؛ أما حساب الاختبار الحالي فيُرجع `TCP_ERROR: proxy request failed` عند تنفيذ `connect()` على بيئة Cloudflare المباشرة، ولذلك يتخطى `./dist.js` افتراضيًا تحقق TCP في البيئة المباشرة، ويمكن فرض تشغيله باستخدام `CF_TEST_TCP=1 ./dist.js`.

### الخطوة 5: تحسين الحجم (`moon-wasm-opt`)

بعد تجميع `release`، تستدعي `lib/build.js` أداة `moon-wasm-opt` (Binaryen 125) المضمنة

| المرحلة | الحجم |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (انخفاض بمقدار 2.2 KB، بنسبة 35.9%) |
| بعد ضغط Brotli | `1.8 KB` |

الأوامر المستخدمة هي كالتالي:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

تنقسم أدوار المعاملات إلى ثلاث مجموعات:

- `--enable-gc --enable-reference-types --enable-multivalue`: تفعيل دعم WasmGC وأنواع المراجع والقيم متعددة الإرجاع.
- `-O4 --converge`: أعلى مستوى من التحسين مع التكرار حتى يستقر الحجم.
- `--strip-debug --strip-producers --strip-target-features`: إزالة معلومات التصحيح وقطع البيانات الوصفية غير المتعلقة بوقت التشغيل.

هناك فئتان من passes لا يمكن تفعيلهما: تتطلب `--gto` / `--remove-unused-types` / `--type-merging` افتراض `--closed-world`، مما يُتلف وحدات المكتبات التي تحتوي على `imports` مستضافة؛ أما `--minify-imports` فتعيد كتابة أسماء الاستيرادات، مما يُتلف اتفاقيات الوحدات والارتباطات المدمجة في `workerd`.

### الخطوة 6: التوجيه والاختبار والنشر

#### توجيه HTTP

| الطريقة | المسار | الوصف |
| --- | --- | --- |
| `GET` | `/` | معلومات وقت التشغيل وwasm exports ودعم JSPI |
| `GET` | `/hello?name=World` | تُمرَّر السلسلة إلى MoonBit لتلحيم التحية ثم تُرجع |
| `GET` | `/analyze?text=Hello%20世界%20👋` | طول UTF-16 وعدد نقاط الرموز والحرف الأول وأول 3 أحرف والنتيجة المعكوسة |
| `POST` | `/echo` | تمرير جسم الطلب كسلسلة وإرجاعه (غير POST يعيد `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | تستدعي MoonBit عبر JSPI خدمة `UPSTREAM.fetch` في المنبع |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | يستدعي MoonBit وحدة `cloudflare:sockets` عبر JSPI |
| أخرى | مسارات أخرى | تُرجع `404` `{ error: "not_found" }` |

#### الاختبار الآلي والنشر

`./test.js` تنفّذ بالتتابع ثلاث خطوات تحقق: البناء والتحقق من تصغير الحجم، والفحص الثابت لخمسة مُصدَّرات من `wasm:js-string` وثوابت `wasm:js/string-constants`، ثم تشغيل `workerd` وخدمة TCP echo المحلية لتنفيذ جميع حالات اختبار HTTP/JSPI/TCP في `lib/cases.js`.

يُنفَّذ النشر عبر الإنترنت مباشرةً من خلال استدعاء Cloudflare Workers REST API v4 بواسطة `./dist.js` و`lib/cloudflare.js`، دون الحاجة إلى تثبيت `wrangler`. قبل النشر، صُدِّر `CF_ID` و`CF_TOKEN` في `~/.config/token/cf.js` (أو حدد المسار عبر `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "رمز API يتمتع بأذونات تحرير Workers";
```

بعد تنفيذ `./dist.js`، سيعيد السكربت تجميع وتحسين ملف `.wasm`، ثم يرفع `mooncf-upstream` و`mooncf-app` ويربطهما بـ `UPSTREAM`، ويفعل النطاقات الفرعية `workers.dev` لكليهما، وبعد ذلك ينفذ التحقق من `onlineCases` على العناوين المنشورة.

#### الأوامر الشائعة

| الأمر | الوصف |
| --- | --- |
| `bun install` | تثبيت التبعيات (بما في ذلك `workerd`) |
| `./build.js` | بناء وتحسين وإخراج حجم `.wasm` وBrotli |
| `./test.js` | تشغيل اختبارات البناء والاستيراد الثابت والاختبار المحلي المتكامل |
| `./dev.js` | تشغيل `workerd` محليًا (`127.0.0.1:8787`) وخدمة TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | النشر على Cloudflare وتشغيل التحقق عبر الإنترنت |
| `CF_TEST_TCP=1 ./dist.js` | النشر وإجبار تشغيل التحقق من TCP عبر الإنترنت |

## خامسًا: الخطة التالية

لقد أثبت المشروع الحالي بالفعل طريقة التعاون بين `wasm-gc` وJS String Builtins وJSPI و`cloudflare:sockets`، وتتمثل الخطة المستقبلية في توسيع هذه القدرات لتصبح مكتبات مستقلة لعملاء PostgreSQL وRedis:

1. **طبقة نقل تدفق البايتات (`mooncf/socket`)**: تحويل طلب النص الأحادي الحالي إلى جسر قراءة/كتابة لتدفق بايتات ثنائي متصل طويل الأمد (`Bytes` / `Uint8Array`)، مع دعم `secureTransport: "off" | "on" | "starttls"` وترقية `socket.startTls()` ومعالجة انتهاء المهلة.
2. **عميل Redis (`mooncf/redis`)**: تنفيذ تحليل وتشفير تدفق RESP2 / RESP3 بلغة MoonBit فقط، مع دعم `AUTH` / `HELLO` وأوامر KV/Hash/List/ZSet الشائعة وPipeline و`MULTI` / `EXEC`.
3. **عميل PostgreSQL (`mooncf/pg`)**: تنفيذ بروتوكول Wire Protocol v3 بلغة MoonBit فقط، بما في ذلك `SSLRequest` و`StartupMessage` ومصادقة Cleartext / MD5 / SCRAM-SHA-256 والاستعلامات المعلمة البسيطة/الممتدة والمعاملات وفك تشفير الأنواع الشائعة.

## سادسًا: المراجع

- [المدونة الرسمية لـ MoonBit: شرح دعم JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [الوثائق الرسمية لـ MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [مستودع مقترح WebAssembly GC](https://github.com/WebAssembly/gc)
- [مقترح WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [مقترح WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [المدونة الرسمية لـ V8: تقديم واجهة برمجة تطبيقات WebAssembly JSPI](https://v8.dev/blog/jspi)
- [مستودع workerd مفتوح المصدر من Cloudflare](https://github.com/cloudflare/workerd)
- [وثائق Cloudflare Workers: مقابس TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [وثائق Cloudflare Workers: أعلام التوافق](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [عنوان العرض التوضيحي المباشر لـ mooncf](https://mooncf-app.5kk.workers.dev/)
