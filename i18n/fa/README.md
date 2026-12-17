# mooncf

پروژه‌ی عملی مینیمال MoonBit `wasm-gc` در کنار `workerd` مستقل. در حال حاضر مسیریابی HTTP، رشته‌های بدون-کپی با JS String Builtins، `fetch` غیرسنکرون با JSPI و اتصال TCP با `cloudflare:sockets` راه‌اندازی شده‌اند؛ حجم بهینه‌شده‌ی `.wasm` برابر 4.0 KB است (1.8 KB پس از فشرده‌سازی Brotli).

بر پایه‌ی همین خط پایه، گام بعدی پروژه پیچیدن `connect()` Cloudflare برای فراهم‌سازی کتابخانه‌های اتصال بومی PostgreSQL (Wire Protocol v3) و Redis (RESP2 / RESP3) به‌منظور استفاده در MoonBit `wasm-gc` خواهد بود.

## ۱. زمینه

Cloudflare Workers و رن‌تایم متن‌باز آن `workerd` بر روی V8 Isolates اجرا می‌شوند و محدودیت‌های سخت‌گیرانه‌ای بر اندازه‌ی بسته و هزینه‌ی راه‌اندازی سرد دارند. در چنین محیطی، ورود زبان‌های غیر-جواسکریپت پیش‌تر عمدتاً در سه نقطه به‌سر می‌خورد:

- **حجم رن‌تایم**: زبان‌های دارای جمع‌آوری زباله (مانند Go) معمولاً باید رن‌تایم و GC را در `.wasm` بگنجانند و حجم آن‌ها اغلب به چند MB می‌رسد؛ Rust کوچک‌تر است، ولی در منطق کسب‌وکار باید با مالکیت و چسب `wasm-bindgen` سروکار داشته باشد.
- **هزینه‌ی رمزگشایی/کدگذاری رشته**: Wasm سنتی نوع رشته‌ی بومی ندارد و هر بار که JS و Wasm رشته‌ها را ردوبدل می‌کنند، باید در حافظه‌ی خطی تبدیل UTF-8 / UTF-16 و کپی حافظه انجام شود.
- **سازگاری ورود/خروجی غیرسنکرون**: منطق لبه به‌شدت به `fetch` و اتصالات شبکه وابسته است؛ Wasm سنکرون سنتی نمی‌تواند مستقیماً منتظر `Promise` جواسکریپت بماند و استفاده از instrument‌کردن Asyncify نیز حجم خروجی را بزرگ‌تر می‌کند.

MoonBit به‌همراه سه ویژگی WebAssembly، هر سه دسته‌ی مشکل را هم‌زمان حل می‌کند:

- **WasmGC**: چیدمان اشیاء و جمع‌آوری زباله مستقیماً به موتور میزبان V8 واگذار می‌شود و نیازی به باندل‌کردن رن‌تایم در `.wasm` نیست.
- **JS String Builtins**: از طریق `wasm:js-string` و `wasm:js/string-constants`، `String` در MoonBit مستقیماً به شیء رشته JS در V8 نگاشت می‌شود و پاس‌دهی و بازگشت بدون-کپی ممکن می‌شود.
- **JSPI (JavaScript Promise Integration)**: از طریق `WebAssembly.Suspending` و `WebAssembly.promising`، V8 استک فراخوانی Wasm را معلق و از نو برمی‌دارد تا MoonBit بتواند با نوشتار سنکرون عادی، APIهای غیرسنکرون میزبان را فراخواند.

`workerd` قدیمی هنگام بارگذاری ماژول‌های `.wasm` ثابت، گزینه‌های کامپایل موردنیاز JS String Builtins را نمی‌داد و نمونه‌سازی ماژول‌های دارای `wasm:js-string` ناموفق بود. نسخه‌ی جدید `workerd` (نسخه‌ی معتبرشده در این مقاله: `workerd@1.20261216.1` / V8 `16.0.141.12`) پرچم سازگاری `wasm_esm_integration_builtins` را افزوده و به‌طور بومی JSPI را فراهم می‌کند تا این ترکیب بتواند به‌طور کامل در محلی و آنلاین اجرا شود.

## ۲. اهداف

1. ارائه‌ی یک قالب پروژه‌ی مینیمال MoonBit `wasm-gc` + `workerd` که به‌راحتی تجزیه و بازاستفاده می‌شود.
2. اعتبارسنجی بدون-کپی بودن `JS String Builtins` روی ASCII، چینی و جفت‌های پروکسی Emoji.
3. اعتبارسنجی پل‌زدن `fetch` غیرسنکرون و اتصال TCP خروجی `cloudflare:sockets` از طریق JSPI.
4. ارائه‌ی پارامترهای حجم‌کاهنده‌ی `moon-wasm-opt`، تست خودکار محلی و اسکریپت انتشار Cloudflare API تا پایه‌سازی کتابخانه‌های اتصال PostgreSQL / Redis در گام‌های بعدی تسهیل شود.

## ۳. ساختار و زنجیره‌ی ابزار

### روابط فراخوانی

```mermaid
flowchart TD
    Client["HTTP Client (curl / مرورگر)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — مسیریابی HTTP"]
        WasmJS["src/worker/wasm.js — پوشش JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"فراخوانی توابع خروجی"| WasmJS
        WasmJS <-->|"String بدون-کپی (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (معلق/بازگردانی JSPI)"| Upstream
        Wasm -.->|"env.tcp (معلق/بازگردانی JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP خروجی"| TcpSrv["سرویس TCP (127.0.0.1:19999 / عمومی)"]
```

`index.js` وظیفه‌ی دریافت درخواست و توزیع مسیریابی را بر عهده دارد، `wasm.js` مسئول نمونه‌سازی `.wasm` و پل‌زدن قابلیت‌های غیرسنکرون با JSPI است و پردازش رشته و انباشت نتایج در `_build/mooncf.wasm` اجرا می‌شود.

### فهرست دایره‌ها

**منابع MoonBit (`src/`)**

- `src/moon.pkg`: پیکربندی ریشه‌ای بسته، اعلام نوع `foreign_library` و گزینه‌های لینک `wasm-gc`
- `src/app.mbt`: خروجی `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` و `moon.pkg`، انباشت رشته و تحلیل Unicode
- `src/fetch/`: `fetch.mbt` و `moon.pkg`، وارد کردن `env.fetch` و بازگردانی خلاصه‌ی پاسخ
- `src/tcp/`：`tcp.mbt` و `moon.pkg`، واردسازی `env.tcp` و بازگرداندن خلاصه پاسخ TCP

**لایه میزبان Worker (`src/worker/`)**

- `src/worker/index.js`：نقطه ورود `workerd` و مسیریابی HTTP
- `src/worker/wasm.js`：ناوهایی wasm و بسته‌بندی `fetch` / `tcp` با JSPI
- `src/worker/tcp.js`：پیاده‌سازی خواندن/نویسندگی `connect()` از `cloudflare:sockets`
- `src/worker/upstream.js`：Worker بالادستی با تأخیر `scheduler.wait()`

**پیکربندی و اسکریپت‌ها (دizin اصلی و `lib/`)**

- `workerd.capnp`：پیکربندی مستقل محلی `workerd`
- `moon.mod`، `package.json`：ماژول MoonBit و فهرست وابستگی‌های Bun
- `build.js` / `lib/build.js`：ترجمه MoonBit، فشرده‌سازی `moon-wasm-opt` و آمار حجم Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：بررسی imports ایستا و تست یکپارچه `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：راه‌اندازی `workerd` محلی و سرویس TCP echo
- `dist.js` / `lib/cloudflare.js`：بارگذاری Worker از طریق API Cloudflare و تأیید در محیط زنده

### نسخه زنجیره ابزار

| ابزار | نسخه |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## چهارم، گام به گام عملی

### گام ۱: ابتدا اجرای برنامه

پس از نصب وابستگی‌ها، `./test.js` را اجرا کنید تا اطمینان حاصل شود که MoonBit، Bun و `workerd` به‌درستی روی سیستم محلی همکاری می‌کنند:

```sh
bun install
./test.js
```

پس از عبور تست، خروجی به این شکل است:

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

برای درخواست دستی از مسیرهای مختلف، `./dev.js` را اجرا کنید تا سرویس محلی راه‌اندازی شود. این اسکریپت همزمان روی `127.0.0.1:8787` (HTTP) و `127.0.0.1:19999` (TCP echo) گوش می‌دهد:

```sh
./dev.js
```

سپس می‌توانید با `curl` از API‌ها مطمئن شوید:

```sh
# وضعیت پیمایشگر، توابع صادراتی و پشتیبانی JSPI
curl http://127.0.0.1:8787/

# ارسال پارامتر چینی و بازگرداندن رشته سلام
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# تجزیه رشته ترکیبی از ASCII، چینی و Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# بازگشت متن چندخطی از طریق POST
curl -X POST --data-binary 'line1
سلام 👋' http://127.0.0.1:8787/echo

# درخواست ناهمگام از رابط بالادستی با تأخیر از طریق JSPI
curl 'http://127.0.0.1:8787/fetch'

# درخواست از سرویس TCP echo روی پورت محلی 19999 با JSPI و connect()
curl 'http://127.0.0.1:8787/tcp'

# ارسال درخواست خام HTTP/1.0 به example.com:80 از طریق TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

کد مخزن نیز در <https://mooncf-app.5kk.workers.dev/> استقرار شده است؛ کافی است `http://127.0.0.1:8787` را در دستورات بالا با آدرس آنلاین جایگزین کنید تا به‌صورت مستقیم قابل دسترسی باشد (محدودیت‌های TCP آنلاین را در گام ۴ ببینید).

### گام ۲: کپی صفر رشته (JS String Builtins)

بدون JS String Builtins، تبادل رشته بین JS و Wasm نیازمند تبدیل کدگذاری و کپی از طریق حافظه خطی است. پس از فعال‌سازی این ویژگی، `String` در MoonBit مستقیماً به مرجع رشته بومی JS در V8 نگاشت می‌شود و دیگر در انتقال پارامتر تابع، بازگشت و اتصال رشته‌ها کپی حافظه خطی انجام نمی‌شود.

فایل پیکربندی پکیج ریشه `src/moon.pkg` به این شکل است:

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

`foreign_library` به این معناست که پکیج ریشه به‌عنوان ماژول کتابخانه برای فراخوانی توسط میزبان ترجمه می‌شود. پکیج‌های فرعی `src/text/moon.pkg`، `src/fetch/moon.pkg` و `src/tcp/moon.pkg` با `pkgtype(kind: "library")` اعلام شده‌اند و گزینه‌های لینک `wasm-gc` یکسان را تنظیم کرده‌اند.

`src/app.mbt` با استفاده از `#export_name(...)` توابع ورودی را صادرات می‌کند و `src/text/text.mbt` مستقیماً از متدهای استاندارد رشته استفاده می‌کند:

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

با ارسال `"Hello 世界 👋"`، `/analyze` مقدار `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` را برمی‌گرداند. ایموجی `👋` دو واحد کدی UTF-16 را اشغال می‌کند، بنابراین `length()` برابر `11` و `char_length()` که بر اساس کدپوینت Unicode شمارش می‌شود، برابر `10` است و `rev()` جفت‌های جانشین را نیز خراب نمی‌کند.

در سمت میزبان باید نشانگر سازگاری در `workerd.capnp` فعال شود:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

در صورت عدم وجود این نشانگر، `workerd` مقدار `wasm:js-string` را به‌عنوان یک import عادی جستجو می‌کند و ناوهایی ناموفق خواهد بود.

با استفاده از `lib/wasm.js` برای تجزیه `_build/mooncf.wasm` می‌توان تمام imports ایستا را مشاهده کرد:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 global ثابت رشته
```

در حالی که در زمان اجرای `workerd` دسترسی به `GET /`، `WebAssembly.Module.imports()` فقط `env` را برمی‌گرداند، زیرا builtins و ثابت‌های رشته‌ای مستقیماً توسط embedder در اختیار قرار داده می‌شوند.

### گام ۳: `fetch` ناهمگام (JSPI)

در حال حاضر `moonbitlang/core/async` پیاده‌سازی حلقه رویداد `wasm-gc` ندارد و فراخوانی مستقیم `@async.sleep` خطای `sleep() is unimplemented on WASM backend` می‌دهد. این پروژه از JSPI برای I/O ناهمگام استفاده می‌کند: سمت MoonBit از نوشتن توابع همگام بهره می‌برد و در حین انتظار، V8 استک فراخوانی Wasm را تعلیق و از سر می‌گیرد.

ابتدا در `src/fetch/fetch.mbt`، تابع واردشدهٔ میزبان `env.fetch` را با امضای هم‌زمان اعلام کنید:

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

سپس در دو طرف `src/worker/wasm.js`، پوشش JSPI را کامل کنید: واردات ناهم‌زمان را با `WebAssembly.Suspending` و نقطهٔ ورود ناهم‌زمان را با `WebAssembly.promising` به‌صورت تابعی که `Promise` برمی‌گرداند، صادر کنید:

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

برای تأیید فرایند تعلیق و بازیابی، `src/worker/upstream.js` با استفاده از `await scheduler.wait(ms)` یک تأخیر ناهم‌زمان واقعی می‌سازد:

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

هنگام درخواست `/fetch?path=/delay?ms=300&text=...`، V8 از طریق `fetchSummary` به Wasm وارد می‌شود و با فراخوانی `host_fetch`، پس از برخورد با واردشدهٔ `Suspending`، فریم پشتهٔ فعلی را تعلیق می‌کند؛ پس از بازگشت پاسخ از `upstream.js`، V8 فریم پشته را بازیابی کرده، اجرای `summarize` را ادامه می‌دهد و سرانجام `Promise` را برآورده می‌سازد

### مرحلهٔ ۴: TCP بومی (`cloudflare:sockets`)

TCP خروجی از همان سازوکار JSPI استفاده می‌کند. `src/tcp/tcp.mbt` ورودی `host_tcp` را اعلام می‌کند و ۶۴ کاراکتر اول را برمی‌دارد و خلاصه‌ای از آن را بازمی‌گرداند:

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

`src/worker/tcp.js` با فراخوانی `connect()` در Cloudflare Workers اتصال را برقرار می‌کند و داده‌های جریان را می‌خواند و می‌نویسد. سقف هر بار خواندن `MAX_BYTES = 65536` است و در انتها، در بخش `finally` سوکت بسته می‌شود:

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

در `src/worker/wasm.js` برای `tcpExchange` بلوک `try/catch` افزوده شده است؛ در صورت بروز خطای اتصال، `"TCP_ERROR: <پیام خطا>"` به MoonBit بازمی‌گردد.

برای اجرای محلی، باید به `workerd` اجازهٔ دسترسی به حلقهٔ محلی (loopback) و شبکه داده شود. در `workerd.capnp` سرویس `internet` پیکربندی شده است:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

`lib/tcp-server.js` همراه روی `127.0.0.1:19999` گوش می‌دهد و پس از دریافت داده، `"echo:" + payload` را بازمی‌نویسد و اتصال را می‌بندد. در نسخهٔ مستقل محلی `workerd`، تمام تست‌های `/tcp` با موفقیت انجام می‌شوند؛ حساب تست فعلی در Cloudflare آنلاین هنگام اجرای `connect()`، `TCP_ERROR: proxy request failed` برمی‌گرداند، بنابراین `./dist.js` به‌صورت پیش‌فرض بررسی TCP آنلاین را رد می‌کند و با `CF_TEST_TCP=1 ./dist.js` می‌توان آن را اجباراً اجرا کرد.

### مرحلهٔ ۵: بهینه‌سازی حجم (`moon-wasm-opt`)

`lib/build.js` پس از کامپایل `release`، ابزار `moon-wasm-opt` (Binaryen 125) که در مجموعهٔ ابزار MoonBit وجود دارد را برای بهینه‌سازی دوم فرآوی می‌کند:

| مرحله | اندازه |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (کاهش 2.2 KB، معادل 35.9٪
| پس از فشرده‌سازی با Brotli | `1.8 KB` |

دستور مورد استفاده به شرح زیر است:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

نقش پارامترها به سه گروه تقسیم می‌شود:

- `--enable-gc --enable-reference-types --enable-multivalue`: فعال‌سازی WasmGC، انواع مرجع و پشتیبانی از چند مقدار بازگشتی.
- `-O4 --converge`: بالاترین سطح بهینه‌سازی و تکرار تا جایی که حجم دیگر تغییری نکند.
- `--strip-debug --strip-producers --strip-target-features`: حذف اطلاعات اشکال‌زدایی و بخش‌های متادیتای غیر مرتبط با زمان اجرا.

دو دسته pass وجود دارد که قابل فعال‌سازی نیست: `--gto` / `--remove-unused-types` / `--type-merging` به فرضیهٔ `--closed-world` نیاز دارند و ماژول‌های کتابخانه‌ای دارای `imports` میزبان را مختل می‌کنند؛ `--minify-imports` نام‌های واردشده را بازنویسی کرده و قرارداد ماژول و پیوندهای داخلی `workerd` را نقض می‌کند.

### مرحلهٔ 6: مسیریابی، آزمایش و انتشار

#### مسیریابی HTTP

| روش | مسیر | توضیح |
| --- | --- | --- |
| `GET` | `/` | اطلاعات RUNTIME، خروجی‌های Wasm و پشتیبانی JSPI |
| `GET` | `/hello?name=World` | رشته ورودی به MoonBit وصل و سلام بازگشتی |
| `GET` | `/analyze?text=Hello%20世界%20👋` | طول UTF-16، تعداد کدپوینت، نخستین کاراکتر، ۳ کاراکتر اول، نتیجهٔ وارونه |
| `POST` | `/echo` | رفت‌وبرگشت رشته بدنه درخواست (در غیر POST پاسخ `405` داده می‌شود) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | فراخوانی `UPSTREAM.fetch` بالادست توسط MoonBit از طریق JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | فراخوانی `cloudflare:sockets` توسط MoonBit از طریق JSPI |
| سایر | سایر مسیرها | پاسخ `404` با `{ error: "not_found" }` |

#### تست خودکار و انتشار

`./test.js` به‌ترتیب سه مرحلهٔ راستی‌آزمایی را انجام می‌دهد: ساخت و راستای کاهش حجم، بررسی ایستا ۵ خروجی `wasm:js-string` و ثابت‌های `wasm:js/string-constants`، و راه‌اندازی `workerd` و سرویس echo TCP محلی برای اجرای همهٔ موارد HTTP/JSPI/TCP در `lib/cases.js`.

استقرار آنلاین با فراخوانی مستقیم REST API v4 Cloudflare Workers از طریق `./dist.js` و `lib/cloudflare.js` انجام می‌شود و نیازی به نصب `wrangler` نیست. پیش از استقرار، در `~/.config/token/cf.js` (یا با مسیر دلخواه از طریق `CF_CONFIG`) مقادیر `CF_ID` و `CF_TOKEN` را export کنید:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "توکن API با دسترسی ویرایش Workers";
```

پس از اجرای `./dist.js`، اسکریپت `.wasm` را به‌صورت بهینه‌شده مجدداً کامپایل می‌کند، `mooncf-upstream` و `mooncf-app` را بارگذاری کرده و `UPSTREAM` را متصل می‌سازد، زیردامنه‌های `workers.dev` هر دو را فعال می‌کند و سپس اعتبارسنجی `onlineCases` را بر آدرس آنلاین اجرا می‌کند.

#### دستورات رایج

| دستور | توضیح |
| --- | --- |
| `bun install` | نصب وابستگی‌ها (شامل `workerd`) |
| `./build.js` | ساخت، بهینه‌سازی و خروجی‌دهی `.wasm` و اندازه Brotli |
| `./test.js` | اجرای ساخت، importهای ایستا و تست‌های یکپارچگی محلی |
| `./dev.js` | اجرای محلی `workerd` (`127.0.0.1:8787`) و سرویس TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | انتشار در Cloudflare و اجرای اعتبارسنجی آنلاین |
| `CF_TEST_TCP=1 ./dist.js` | انتشار و اجرای اجباری اعتبارسنجی TCP آنلاین |

## پنج، برنامه‌های آتی

پروژهٔ فعلی روش همکاری `wasm-gc`، JS String Builtins، JSPI و `cloudflare:sockets` را تأیید کرده است؛ برنامهٔ آتی، گسترش این قابلیت به‌عنوان کتابخانه‌های مستقل کلاینت PostgreSQL و Redis بر همین مبناست:

1. **لایهٔ انتقال جریان بایتی (`mooncf/socket`)**: تبدیل درخواست تک‌باری متنی فعلی به پلِ خواندن/نوشتن جریان باینری بایتی با اتصال بلند (`Bytes` / `Uint8Array`)، با پشتیبانی از `secureTransport: "off" | "on" | "starttls"`، ارتقاء `socket.startTls()` و مدیریت مهلت.
2. **کلاینت Redis (`mooncf/redis`)**: پیاده‌سازی تجزیه و کدگذاری جریان‌دار RESP2 / RESP3 با MoonBit خالص، با پشتیبانی از `AUTH` / `HELLO`، دستورات رایج KV/Hash/List/ZSet، Pipeline و `MULTI` / `EXEC`.
3. **کلاینت PostgreSQL (`mooncf/pg`)**: پیاده‌سازی Wire Protocol v3 با MoonBit خالص، شامل `SSLRequest`، `StartupMessage`، احراز هویت Cleartext / MD5 / SCRAM-SHA-256، پرس‌وجوهای پارامتری Simple/Extended Query، تراکنش‌ها و کدگشایی انواع رایج.

## شش، منابع

- [وبلاگ رسمی MoonBit: توضیح پشتیبانی JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [مستندات رسمی MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [مخزن پیشنهاد WebAssembly GC](https://github.com/WebAssembly/gc)
- [پیشنهاد WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [پیشنهاد یکپارچگی جاوااسکریپت Promise با WebAssembly (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [وبلاگ رسمی V8: معرفی API JSPI در WebAssembly](https://v8.dev/blog/jspi)
- [مخزن متن‌واضح workerd در Cloudflare](https://github.com/cloudflare/workerd)
- [مستندات Cloudflare Workers: سوکت‌های TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [مستندات Cloudflare Workers: پرچم‌های سازگاری](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [آدرس نمایش آنلاین mooncf](https://mooncf-app.5kk.workers.dev/)
