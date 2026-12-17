# mooncf

פרויקט מינימלי ליישום של MoonBit `wasm-gc` עם `workerd` עצמאי. נכחו כבר ניווט HTTP, מחרוזות ללא העתקה באמצעות JS String Builtins, `fetch` אסינכרוני באמצעות JSPI וחיבורי TCP של `cloudflare:sockets`. לאחר האופטימיזציה גודל `.wasm` הוא 4.0 KB (1.8 KB לאחר דחיסת Brotli).

על בסיס קו הבסיס הזה, השלב הבא של הפרויקט יהיה לארוז ספריות חיבור מקוריות ל-PostgreSQL (Wire Protocol v3) ול-Redis (RESP2 / RESP3), באמצעות `connect()` של Cloudflare, להצמיד ל-MoonBit `wasm-gc`.

## א. רקע

Cloudflare Workers וסביבת ההרצה בקוד-פּתוח שלה, `workerd`, פועלים על V8 Isolates, עם הגבלות חמורות על גודל חבילת הסקריפט ועל זמן ההפעלה הקרה. בהקשר כזה, הכנסת שפות שאינן JavaScript נתקלה בעבר בעיקר בשלושה מכשולים:

- **נפח סביבת ההרצה**: שפות עם איסוף זבל (למשל Go) דורשות בדרך כלל לשלב את סביבת ההרצה ואת ה־GC יחד בתוך `.wasm`, כך שהנפח מגיע לעיתים לכמה MB; Rust אכן קטן יותר בנפח, אך בלוגיקה העסקית יש צורך לטפל בזכויות בעלות ובקוד הדבקה של `wasm-bindgen`.
- **עלות קידוד/פענוח מחרוזות**: ל־Wasm המסורתי אין סוג מחרוזת מובנה, ולכן בכל פעם ש־JS ו־Wasm מעבירים מחרוזות זה לזה יש לבצע המרה בין UTF-8 ל־UTF-16 והעתקת זיכרון בזיכרון הליניארי.
- **התאמה לקלט/פלט אסינכרוני**: לוגיקת קצה מסתמכת במידה רבה על `fetch` וחיבורי רשת, ואילו Wasm סינכרוני מסורתי אינו יכול לחכות ישירות ל־`Promise` של JS; מעבר לinstrumentation של Asyncify מגדיל שוב את נפח התוצר.

MoonBit ושלוש תכונות של WebAssembly פותרות יחד את שלושת סוגי הבעיות האלה:

- **WasmGC**: פריסת אובייקטים ואיסוף זבל מופקדים ישירות על מנוע V8 המארח, כך שאין צורך לארוז סביבת הרצה בתוך `.wasm`.
- **JS String Builtins**: באמצעות `wasm:js-string` ו־`wasm:js/string-constants`, `String` של MoonBit מתאים ישירות לאובייקט מחרוזת JS ב־V8, ומאפשר העברה והחזרה ללא העתקה (zero-copy).
- **JSPI (JavaScript Promise Integration)**: באמצעות `WebAssembly.Suspending` ו־`WebAssembly.promising`, V8 משהה ומחזיר את ערימת הקריאות של Wasm, כך ש־MoonBit יכול להקריא API אסינכרוני של המארח בכתיבה סינכרונית רגילה.

בגרסאות המוקדמות של `workerd`, בעת טעינת מודולי `.wasm` סטטיים, לא הועברו אפשרויות הקומפילציה הנדרשות ל־JS String Builtins, ולכן מודולים המכילים `wasm:js-string` נכשלו בהתאגדות. בגרסה החדשה של `workerd` (הגרסה שנבדקה במאמר זה: `workerd@1.20261216.1` / V8 `16.0.141.12`) נוסף דגל ההתאמה `wasm_esm_integration_builtins`, וכן תמיכה מובנית ב־JSPI, כך שהשילוב הזה רץ במלואו הן מקומית והן בסביבת הפעילות.

## 2. יעדים

1. לספק תבנית מינימלית של פרויקט MoonBit המשלבת `wasm-gc` ו־`workerd`, שאפשר לפרק ולשלב מחדש בקלות.
2. לאמת אינטראקציה ללא העתקה (zero-copy) של `JS String Builtins` על ASCII, סינית וזוגות surrogate של Emoji.
3. לאמת גישור על־ידי JSPI של `fetch` אסינכרוני וחיבורי TCP יוצאים של `cloudflare:sockets`.
4. לציין פרמטרים לחיתוך נפח של `moon-wasm-opt`, בדיקות אוטומטיות מקומיות וסקריפטים לפרסום דרך Cloudflare API, על־מנת לבסס יסודות להמשך עטיפת ספריות חיבור ל־PostgreSQL / Redis.

## 3. מבנה ושרשרת כלים

### יחסי קריאה

```mermaid
flowchart TD
    Client["HTTP Client (curl / דפדפן)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — ניתוב HTTP"]
        WasmJS["src/worker/wasm.js — עטיפת JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"קורא את הפונקציה המיוצאת"| WasmJS
        WasmJS <-->|"String ללא העתקה (פונקציות מובנות של JS String)"| Wasm
        Wasm -.->|"env.fetch (השהיה/המשך של JSPI)"| Upstream
        Wasm -.->|"env.tcp (השהיה/המשך של JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP יוצא"| TcpSrv["שירות TCP (127.0.0.1:19999 / רשת ציבורית)"]
```

`index.js` אחראי לקבלת בקשות ולהפנייתן לפי מסלולים, ואילו ‏`wasm.js` אחראי ליצירת מופע של ‏`.wasm` ולחיבור יכולות אסינכרוניות באמצעות JSPI; עיבוד המחרוזות והרכבת התוצאות מתבצעים ב-`_build/mooncf.wasm`.

### רשימת הספריות

**קוד המקור של MoonBit (`src/`)**

- `src/moon.pkg`: הגדרת החבילה השורש, המצהירה על סוג `foreign_library` ועל אפשרויות הקישור של `wasm-gc`
- `src/app.mbt`: מייצא את `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: ‏`text.mbt` ו-`moon.pkg`, לצירוף מחרוזות וניתוח Unicode
- `src/fetch/`: ‏`fetch.mbt` ו-`moon.pkg`, המייבאים את `env.fetch` ומחזירים תקציר של התגובה
- `src/tcp/`：`tcp.mbt` ו-`moon.pkg`，מייבא `env.tcp` ומחזיר תקציר של תגובת TCP

**שכבת המארח של Worker（`src/worker/`）**

- `src/worker/index.js`：נקודת כניסה של `workerd` ונתיבי HTTP
- `src/worker/wasm.js`：מייצר אינסטנציה של wasm ומגשר על `fetch` / `tcp` באמצעות JSPI
- `src/worker/tcp.js`：מימוש קריאה וכתיבה של `connect()` מ-`cloudflare:sockets`
- `src/worker/upstream.js`：Worker עליון עם השהיה באמצעות `scheduler.wait()`

**תצורה וסקריפטים（הספרייה הראשית ו-`lib/`）**

- `workerd.capnp`：תצורה מקומית עצמאית של `workerd`
- `moon.mod` ו-`package.json`：רשימת מודולים של MoonBit ותלותיות של Bun
- `build.js` / `lib/build.js`：מcompילציה של MoonBit, דחיסה באמצעות `moon-wasm-opt` וחשבון נפח Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：בדיקת ייבואים סטטיים ובדיקות אינטגרציה של `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：הפעלת `workerd` מקומי ושירות TCP echo
- `dist.js` / `lib/cloudflare.js`：העלאת Worker דרך Cloudflare API ואימות מקוון

### גרסאות שרשרת הכלים

| כלי | גרסה |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## ד'. שלב אחר שלב

### שלב 1: תחילה להריץ

לאחר התקנת התלותיות, הפעילו את `./test.js` כדי לוודא ש-MoonBit, Bun ו-`workerd` פועלים יחדיו כשורה במכונה המקומית:

```sh
bun install
./test.js
```

לאחר שהבדיקה עוברת, הפלט הבא יוצג:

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

אם רוצים לבצע בקשות ידניות לכל נתיב, ניתן להפעיל `./dev.js` כדי להריץ שירות מקומי. הסקריפט יאזן בו-זמנית על `127.0.0.1:8787`（HTTP）ועל `127.0.0.1:19999`（TCP echo）:

```sh
./dev.js
```

לאחר מכן ניתן לאמת את הממשק באמצעות `curl`:

```sh
# מצב ה-runtime, פונקציות מיובאות ומצב תמיכת JSPI
curl http://127.0.0.1:8787/

# מעבירים פרמטר בסינית, מקבלים בחזרה מחרוזת ברכה
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ניתוח מחרוזת המשלבת ASCII, סינית ו-Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# הלוך-חזרה של טקסט רב-שורות באמצעות POST
curl -X POST --data-binary 'line1
שלום 👋' http://127.0.0.1:8787/echo

# בקשה אסינכרונית דרך JSPI לממשק העליון עם השהיה
curl 'http://127.0.0.1:8787/fetch'

# בקשה דרך JSPI ו-`connect()` לשירות TCP echo מקומי על פורט 19999
curl 'http://127.0.0.1:8787/tcp'

# שליחת בקשת HTTP/1.0 גולמית דרך TCP אל example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

קוד המאגר פורסם גם ב-<https://mooncf-app.5kk.workers.dev/>. החליפו את `http://127.0.0.1:8787` שבפקודות שלעיל בכתובת המקוונת כדי לגשת ישירות（הגבלות ה-TCP המקוון מפורטות בשלב 4）.

### שלב 2: העברת מחרוזות ללא העתקה（JS String Builtins）

ללא JS String Builtins, החלפת מחרוזות בין JS ל-Wasm דורשת המרת קידוד והעתקה דרך הזיכרון הלינארי. לאחר הפעלת התכונה, ה-`String` של MoonBit תואם ישירות להפניה של מחרוזת JS טבעית ב-V8, ולכן אין העתקת זיכרון לינארי בהעברת פרמטרים, בחזרת ערכים ובחיבור מחרוזות.

קובע התצורה של החבילה הראשית `src/moon.pkg` הוא:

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

`foreign_library` מציינת שהחבילה הראשית מcompילת למודול ספרייה לקריאה מצד המארח. החבילות המשניות `src/text/moon.pkg`, `src/fetch/moon.pkg` ו-`src/tcp/moon.pkg` מוגדרות כ-`pkgtype(kind: "library")` עם אותן אפשרויות קישור של `wasm-gc`.

`src/app.mbt` משתמש ב-`#export_name(...)` כדי לייצא את פונקציית הכניסה, ו-`src/text/text.mbt` משתמש ישירות בשיטות מחרוזת סטנדרטיות:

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

בעת העברת `"Hello 世界 👋"`, `/analyze` מחזיר `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. ה-Emoji `👋` תופס 2 יחידות קוד UTF-16, ולכן `length()` שווה `11`, ואילו `char_length()`, המונה לפי נקודות קוד Unicode, שווה `10`; גם `rev()` אינו פוגע בזוגי הפרוקסי.

מצד המארח יש להפעיל את דגל התאימות ב-`workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

אם הדגל חסר, `workerd` יחפש את `wasm:js-string` כייבוא רגיל, וייצור האינסטנציה ייכשל.

ניתוח `_build/mooncf.wasm` באמצעות `lib/wasm.js` מראה את כל הייבואים הסטטיים:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 קבועי מחרוזות global
```

בעת גישה ל-`GET /` בזמן הפעלת `workerd`, `WebAssembly.Module.imports()` מחזיר רק `env`, משום שה-embedder מספק ישירות את ה-builtins ואת קבועי המחרוזות.

### שלב 3: `fetch` אסינכרוני（JSPI）

`moonbitlang/core/async` אינו כולל כרגע מימוש של לולאת אירועים ל-`wasm-gc`, ולכן קריאה ישירה ל-`@async.sleep` תמסר את השגיאה `sleep() is unimplemented on WASM backend`. הפרויקט הזה משתמש ב-JSPI להתחברות ל-I/O אסינכרוני: מצד MoonBit נשמרת כתיבה סינכרונית של פונקציות, ובעת ההמתנה V8 תולה ומחזירה את ערימת הקריאות של Wasm.

קודם כל, ציינו את פונקציית יבוא המארח `env.fetch` בחתימה סנכרונית ב־`src/fetch/fetch.mbt`:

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

לאחר מכן, יש לעטוף את יבואים ויצירות ב־JSPI משני הצדדים ב־`src/worker/wasm.js`: יבואים אסינכרוניים מעוטפים ב־`WebAssembly.Suspending`, ונקודות כניסה אסינכרוניות מיוצאות באמצעות `WebAssembly.promising` כפונקציות החוזרות `Promise`:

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

כדי לאמת את תהליך התלייה וההמשך, `src/worker/upstream.js` משתמש ב־`await scheduler.wait(ms)` ליצירת השהה אסינכרונית אמיתית:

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

בעת ביצוע הבקשה ל־`/fetch?path=/delay?ms=300&text=...`, V8 נכנס ל־Wasm דרך `fetchSummary`, קורא ל־`host_fetch` המפעיל את יבוא ה־`Suspending` ותולת את מסגרת המסגר הנוכחי; לאחר חזרת התגובה מ־`upstream.js`, V8 מחליף את המסגר, ממשיך לבצע את `summarize` ובסוף מגשים את ה־`Promise`.

### שלב 4: TCP יישורי (`cloudflare:sockets`)

חיבורי TCP יוצאים מחזירים את מנגנון ה־JSPI זהה. `src/tcp/tcp.mbt` מצהיר על יבוא ה־`host_tcp` ומקצץ את 64 התווים הראשונים כדי להחזיר תקציר:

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

`src/worker/tcp.js` קורא ל־`connect()` של Cloudflare Workers להתקנת חיבור ולקריאה/כתיבה של נתוני זרם, עם הגבלת קריאה בודדת של `MAX_BYTES = 65536`, ובסיום מסגר את הסוכט ב־`finally`:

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

`src/worker/wasm.js` מעטף את `tcpExchange` ב־`try/catch`, ובמקרה של שגיאת חיבור מחזיר ל־MoonBit את `"TCP_ERROR: <מסר שגיאה>"`.

ריצה מקומית דורשת לאפשר ל־`workerd` גישה ל־loopback מקומי ולרשת. `workerd.capnp` מגדיר את שירות ה־`internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

ה־`lib/tcp-server.js` המלווה מקשיב ל־`127.0.0.1:19999`, כותב חזרה `"echo:" + payload` עם קבלת נתונים ומסגור את החיבור. תחת `workerd` מקומי עצמאי, כל בדיקות ה־`/tcp` עוברות בהצלחה; חשבון הבדיקה הנוכחי בפריסת Cloudflare מחזיר `TCP_ERROR: proxy request failed` בעת ביצוע `connect()`, ולכן `./dist.js` מדלג על אימות ה־TCP בפורטל על ידי ברירת המחדל; ניתן להריץ בכפייה באמצעות `CF_TEST_TCP=1 ./dist.js`.

### שלב 5: אופטימיזציית נפח (`moon-wasm-opt`)

`lib/build.js` קורא ל־`moon-wasm-opt` (Binaryen 125) הנכלל בכלי עבודה של MoonBit לאופטימיזציה משנית לאחר בניית `release`:

| שלב | גודל |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (הפחתה של 2.2 KB, ירידה של 35.9%) |
| לאחר דחיסת Brotli | `1.8 KB` |

הפקודות המשמשות כדלקמן:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

השפעת הפרמטרים מחולקת לשלוש קבוצות:

- `--enable-gc --enable-reference-types --enable-multivalue`: מפעיל תמיכה ב־WasmGC, סוגי רפרנט ומספר ערכים מרובים.
- `-O4 --converge`: אופטימיזציה ברמה הגבוהה ביותר, עם איטרציה עד שהגודל אינו משתנה.
- `--strip-debug --strip-producers --strip-target-features`: מסיר מידע ניפוי באגים וחלקי מטא־נתונים שאינם של זמן הרצה.

ישנם שני סוגי פאסים שאינם ניתנים להפעלה: `--gto` / `--remove-unused-types` / `--type-merging` דורשים את הנחת ה־`--closed-world` ויפגעו במודולי ספרייה עם `imports` של מארח; `--minify-imports` כותב מחדש את שמות היבואים ופוגע בהסכמי המודול והקישורים המובנים של `workerd`.

### שלב 6: התוויית מסלול, בדיקות ופריסה

#### התוויית מסלול HTTP

| מתודה | נתיב | תיאור |
| --- | --- | --- |
| `GET` | `/` | מידע על הרצה, ייצואי wasm ותמיכת JSPI |
| `GET` | `/hello?name=World` | מחרוזת מועברת ל־MoonBit, בירוך מקושר ומוחזר |
| `GET` | `/analyze?text=Hello%20世界%20👋` | אורך UTF-16, מספר נקודות קוד, תו ראשון, 3 תווים ראשונים, תוצאה הפוכה |
| `POST` | `/echo` | מסירה והחזרה של מחרוזת גוף הבקשה (בלי POST מוחזר `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit קורא ל־`UPSTREAM.fetch` דרך JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit קורא ל־`cloudflare:sockets` דרך JSPI |
| אחר | נתיבים אחרים | מוחזר `404` `{ error: "not_found" }` |

#### בדיקות אוטומטיות ופריסה

`./test.js` מבצע שלוש דרגות אימות לסדר: בנייה ואימות הפחתת נפח, בדיקה סטטית של 5 ייצואים ב־`wasm:js-string` וקבועי `wasm:js/string-constants`, והרמת `workerd` עם שירות echo מקומי של TCP כדי להריץ את כל המקרים של HTTP/JSPI/TCP מ־`lib/cases.js`.

פריסה לפורטל מתבצעת על ידי `./dist.js` ו־`lib/cloudflare.js` היוצרים ישירות ל־Cloudflare Workers REST API v4, ללא צורך בהתקנת `wrangler`. לפני הפריסה יש לייצא `CF_ID` ו־`CF_TOKEN` ב־`~/.config/token/cf.js` (או לציין נתיב באמצעות `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token עם הרשאות עריכה ל-Workers";
```

לאחר הרצת `./dist.js`, הסקריפט יבצע שוב קומפילציה ואופטימיזציה של `.wasm`, יעלה את `mooncf-upstream` ואת `mooncf-app` ויקשר את `UPSTREAM`, יפעיל את תת-הדומיין `workers.dev` לשניהם, ולאחר מכן יבצע את בדיקת `onlineCases` על הכתובת המקוונת.

#### פקודות נפוצות

| פקודה | תיאור |
| --- | --- |
| `bun install` | התקנת תלויות (כולל `workerd`) |
| `./build.js` | בנייה, אופטימיזציה והפקת `.wasm` וגודל Brotli |
| `./test.js` | הרצת בנייה, ייבואים סטטיים ובדיקות אינטגרציה מקומיות |
| `./dev.js` | הפעלת `workerd` מקומי (`127.0.0.1:8787`) ושירות TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | פרסום ל-Cloudflare והרצת בדיקות מקוונות |
| `CF_TEST_TCP=1 ./dist.js` | פרסום והרצה כפויה של בדיקת TCP מקוונת |

## ה. תוכניות להמשך

הפרויקט הנוכחי אימת את אופן שיתוף הפעולה בין `wasm-gc`, JS String Builtins, JSPI ו-`cloudflare:sockets`. בהמשך מתוכנן להרחיב על בסיס זה את היכולות לספריות לקוח עצמאיות עבור PostgreSQL ו-Redis:

1. **שכבת העברת זרם בתים (`mooncf/socket`)**: להמיר את בקשת הטקסט החד-פעמית הנוכחית לגשר קריאה-כתיבה של זרם בתים בינארי בחיבור מתמשך (`Bytes` / `Uint8Array`), עם תמיכה ב-`secureTransport: "off" | "on" | "starttls"`, בשידרוג באמצעות `socket.startTls()` ובטיפול בזמן המתנה.
2. **לקוח Redis (`mooncf/redis`)**: לממש ב-MoonBit טהור ניתוח וקידוד זורמים של RESP2 / RESP3, עם תמיכה ב-`AUTH` / `HELLO`, בפקודות נפוצות ל-KV/Hash/List/ZSet, ב-Pipeline וב-`MULTI` / `EXEC`.
3. **לקוח PostgreSQL (`mooncf/pg`)**: לממש ב-MoonBit טהור את Wire Protocol v3, לרבות `SSLRequest`, `StartupMessage`, אימות Cleartext / MD5 / SCRAM-SHA-256, שאילתות מפרמטיות ב-Simple/Extended Query, טרנזקציות ופענוח סוגי נתונים נפוצים.

## ו. מקורות

- [בלוג MoonBit רשמי: הסבר על תמיכת JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [תיעוד MoonBit רשמי](https://docs.moonbitlang.com/en/latest/index.html)
- [מאגר הצעת WebAssembly GC](https://github.com/WebAssembly/gc)
- [הצעת WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [הצעת WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [בלוג V8 רשמי: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [מאגר open-source של Cloudflare workerd](https://github.com/cloudflare/workerd)
- [תיעוד Cloudflare Workers: נתיבי TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [תיעוד Cloudflare Workers: דגלי תאימות](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [כתובת הדגמה מקוונת של mooncf](https://mooncf-app.5kk.workers.dev/)
