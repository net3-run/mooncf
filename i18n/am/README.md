# mooncf

MoonBit `wasm-gc` እና በራሱ ገና የሚሠራ `workerd` ዝቅተኛ የተግባር ፕሮጀክት። አሁን HTTP ሮውቲንግ፣ JS String Builtins የዜሮ-ኮፒ ስትሪንግ፣ JSPI አሲንክሮኒስ `fetch` እና `cloudflare:sockets` TCP ግንኙነት ተሳኩ፤ ከተመቻቸ በኋላ የ`.wasm` መጠን 4.0 KB (Brotli ከተጫነ በኋላ 1.8 KB) ነው።

በዚህ መነሻ መሠረት፣ የፕሮጀክቱ ቀጣይ እርምጃ Cloudflare `connect()`ን መጠቅለል በማድረግ ለMoonBit `wasm-gc` የሚውሉ የPostgreSQL (Wire Protocol v3) እና Redis (RESP2 / RESP3) ተፈጥሯዊ የግንኙነት ላይብረሪዎችን መፍጠር ነው።

## አንድ፣ ዳራ

Cloudflare Workers እና የክፍት-ምንጭ ሥራ-ጊዜ `workerd` በV8 Isolates ላይ ይሠራሉ፤ ስለዚህ በስክሪፕት ፓኬጅ መጠን እና ቀዝቃ-ማስጀመሪያ ጊዜ ላይ ጥብቅ ገደቦች አሉ። በዚህ አካባቢ ከJavaScript ውጭ ቋንቋን ማስገባት ከዚህ በፊት በዋናነት በሦስት ችግሮች ይገደብ ነበር፦

- **የሥራ-ጊዜ መጠን**፦ የጎሳጎሳ ማጥረጊያ ያላቸው ቋንቋዎች (ለምሳሌ Go) በተደጋጋሚ የሥራ-ጊዜን እና GCን በ`.wasm` ውስጥ ማካተት ስለሚገባው፣ መጠኑ ብዙ ጊዜ ጥቂት MB ይደርሳል፤ Rust መጠን ቢያንስ ቢሆንም፣ በንግድ ሎጂክ ውስጥ ባለቤትነትን እና `wasm-bindgen` ገብጋቢ ኮድን መቈየት ያስፈልጋል።
- **የስትሪንግ ኢንኮድ/ዲኮድ ወጪ**፦ ባህላዊ Wasm ተፈጥሯዊ የስትሪንግ ዓይነት ስለሌለው፣ ሁልጊዜ JS እና Wasm ስትሪንግ በሚለዋወጡበት ጊዜ በሊኒያር ሜሞሪ ውስጥ UTF-8 / UTF-16 ለውጥ እና የሜሞሪ ኮፒ መከናወን ያስፈልጋል።
- **የአሲንክሮኒስ I/O ማስተካከያ**፦ የዳርቻ ሎጂክ በአብዛኛው `fetch` እና የመረብ ግንኙነቶች ላይ ይመሰረታል፤ ባህላዊ ሲንክሮኒስ Wasm የJS `Promise`ን በቀጥታ መጠበቅ ስለማይችል፣ Asyncify መርፍ መጠቀም ደግሞ የመጨረሻውን ፋይል መጠን ያሳድጋል።

MoonBit እና ሦስቱ የWebAssembly ባህሪያት በአንድ ጊዜ እነዚህን ሦስት ዓይነት ችግሮች ፈትተዋል፦

- **WasmGC**፦ የኦብጀክት አደራደር እና የጎሳጎሳ ማጥረጊያ በቀጥታ ለአስተናጋጁ V8 ኢንጂን ይተዋል፤ ስለዚህ የሥራ-ጊዜውን በ`.wasm` ውስጥ ማካተት አያስፈልግም።
- **JS String Builtins**፦ `wasm:js-string` እና `wasm:js/string-constants`ን በመጠቀም፣ የMoonBit `String` በቀጥታ በV8 ውስጥ ካሉት የJS ስትሪንግ ኦብጀክቶች ጋር እንዲዛመድ ያደርጋል፤ ይህም የዜሮ-ኮፒ መስጠትና መመለስ ያስችላል።
- **JSPI (JavaScript Promise Integration)**፦ `WebAssembly.Suspending` እና `WebAssembly.promising`ን በመጠቀም V8 የWasm ጥሪ ስታክን ይቆማል እና ዳግም ይጀምረዋል፤ በዚህም MoonBit የአስተናጋጁን አሲንክሮኒስ API በመደበኛ ሲንክሮኒስ ጽሑፍ መጠቀም ይችላል።

ቀደም ሲል `workerd` የቋሚ `.wasm` ሞዱሎችን ሲጫን ለJS String Builtins የሚያስፈልጉትን የኮምፓይለሽን አማራጮች አያስገባም ነበር፤ ይህም `wasm:js-string` ያላቸው ሞዱሎች ሊከናወኑ እንዳይችሉ ያደርግ ነበር። አዲሱ `workerd` (በዚህ ጽሑፍ የተረጋገጠው ስሪት `workerd@1.20261216.1` / V8 `16.0.141.12`) የ`wasm_esm_integration_builtins` መስማማት ምልክትን ጨምሯል፤ እንዲሁም JSPIን በተፈጥሮ ስለሚያቀርብ፣ ይህ ስብስብ በአካልም ሆነ በኦንላይን ሙሉ በሙሉ ሊሠራ ይችላል።

## ሁለት፣ ዓላማ

1. በቀጥታ ሊከፋፈልና እንደገና ሊጠቀም የሚችል የMoonBit `wasm-gc` + `workerd` ዝቅተኛ የፕሮጀክት ቅርጽ መስጠት።
2. በASCII፣ ቻይንኛ እና Emoji ፕሮክሲ ጥምረቶች ላይ `JS String Builtins` የዜሮ-ኮፒ የመስተጋብር ችሎታን ማረጋገጥ።
3. በJSPI በኩል አሲንክሮኒስ `fetch` እና `cloudflare:sockets` የውጭ-ወደ-ውጭ TCP ግንኙነትን ማገናኘትን ማረጋገጥ።
4. `moon-wasm-opt` የመጠን-ገባዝ ማስቀነስ መለኪያዎችን፣ የአካል አውቶማቲክ ሙከራዎችን እና የCloudflare API ለቀቂያ ስክሪፕቶችን ማቅረብ፤ ይህም በኋላ የPostgreSQL / Redis የግንኙነት ላይብረሪዎችን ለመጠቅለል መሠረት ይጥላል።

## ሦስት፣ መዋቅር እና የመሣሪያ ሰንሰለት

### የጥሪ ግንኙነቶች

```mermaid
flowchart TD
    Client["HTTP Client (curl / ዳሳሽ)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP ሮውቲንግ"]
        WasmJS["src/worker/wasm.js — JSPI ማሸፈኛ (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"የተወጣ ፈንክሽን ይጥራል"| WasmJS
        WasmJS <-->|"የዜሮ-ኮፒ String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI ማቆም/መልሶ-ማስጀመር)"| Upstream
        Wasm -.->|"env.tcp (JSPI ማቆም/መልሶ-ማስጀመር)"| TcpJS
    end

    TcpJS -->|"connect() የውጭ-ወደ-ውጭ TCP"| TcpSrv["TCP አገልጋይ (127.0.0.1:19999 / የህዝብ መረብ)"]
```

`index.js` ጥያቄዎችን ለመቀበልና ሮውቶችን ለማከፋፈል ይሠራል፣ `wasm.js` ደግሞ `.wasm`ን ለመከናወን እና JSPIን በመጠቀም አሲንክሮኒስ ችሎታዎችን ለማገናኘት ይሠራል፤ የስትሪንግ ማቀናበሪያ እና የውጤት ማሰባሰብ ደግሞ `_build/mooncf.wasm` ውስጥ ይከናወናል።

### የዳይሬክቶሪ ዝርዝር

**የMoonBit ምንጭ ኮድ (`src/`)**

- `src/moon.pkg`፦ የመሠረት ፓኬጅ ኮንፊገሬሽን፣ `foreign_library` ዓይነትን እና `wasm-gc` የማያያዝ አማራጮችን ይገልጻል።
- `src/app.mbt`፦ `hello` / `analyze` / `fetch_summary` / `tcp_exchange`ን ይወጣል።
- `src/text/`፦ `text.mbt` እና `moon.pkg`፣ የስትሪንግ ማጣመር እና Unicode ትንተና።
- `src/fetch/`፦ `fetch.mbt` እና `moon.pkg`፣ `env.fetch`ን ያስገባል እና የምላሽ ማጠቃለያን ይመልሳል።
- `src/tcp/`፡ `tcp.mbt` ከ `moon.pkg`፣ `env.tcp`ን ያስገባ እና የ TCP ምላሽ ማጠቃለያ ይመልሳል

**የ Worker ምቤት ደረጃ (`src/worker/`)**

- `src/worker/index.js`፡ የ `workerd` መግቢያ ነጥብ እና የ HTTP መንዳት
- `src/worker/wasm.js`፡ wasmን ይፈጥራል እና `fetch` / `tcp`ን በ JSPI ያጠጋ
- `src/worker/tcp.js`፡ የ `cloudflare:sockets` `connect()` የንብ/ጻፊ ሥራ
- `src/worker/upstream.js`፡ በ `scheduler.wait()` መዘግተት ያላ ላይኛው Worker

**ትዥብ እና ስክሮቶች (ግድግዋ ስፍት እና `lib/`)**

- `workerd.capnp`፡ የአካባቢ ግል የ `workerd` ትዥብ
- `moon.mod`፣ `package.json`፡ የ MoonBit ሞጁሉ እና የ Bun መስፈጫ ማዕቀጥ
- `build.js` / `lib/build.js`፡ MoonBitን ይጋጭሳል፣ የ `moon-wasm-opt` ማሸማሸመት እና የ Brotli መጠን ስታቲስቲክስ
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`፡ ላክስታቲክ የ imports ምርመራ እና የ `workerd` አቆራራይ ፈተና
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`፡ አካባቢያዊ `workerd` እና TCP echo አገልግሎት ያነሳል
- `dist.js` / `lib/cloudflare.js`፡ በ Cloudflare API Workerን ይላካል እና የ በመስመር ላይ ማረጋገጫ ያደርጋል

### የ መሣሪያ ሰንሰለት ስሪቶች

| መሣሪያ | ስሪት |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## አራት፣ ደረጃ በደረጃ በ እጅ ሥራ

### ደረጃ 1፡ መጀመሪያ አስጀምረው

መስፈጊያዎችን ከተጫነክ `./test.js`ን ተግብር፣ በአካባቢያችሁ MoonBit፣ Bun እና `workerd` በትክክል እንደሚሰሩ ይረጋግጡ፦

```sh
bun install
./test.js
```

ፈተናዎች ከሳኩ ውጤት እንዲህ ይቆጠባል፦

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

የተለየ መንዳትን በእጅ ለማድረግ ቢፈልጉ፣ `./dev.js`ን ለአካባቢያዊ አገልግሎት ያነሱ። ይህ ስክሮ ከ `127.0.0.1:8787` (HTTP) እና `127.0.0.1:19999` (TCP echo) ጋር በአንድ ጊዜ ይጽታል፦

```sh
./dev.js
```

ከዚያ በ `curl` በኩል መንዳቶቹን ማረጋገጥ ይቻላል፦

```sh
# የራንታይም፣ የተለቀቁ ፋንክሽኖች እና JSPI ድግፍ ዜሬ
curl http://127.0.0.1:8787/

# ቀንብ ቋንቋ መለክዎችን ማስገባት፣ የሰላም ምክብብ ግላስ ንጽጽፋት ማስመለስ
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII፣ ቀንብ ቋንቋ እና Emoji የተዋሃዱ ግላስ ንጽጽፋት ትንተና
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# በብዙ መስመር ጽሑፍ POST መላያ
curl -X POST --data-binary 'line1
ሰላም 👋' http://127.0.0.1:8787/echo

# በ JSPI ወደ ላይኛው የመንገድ አገናኝ ተመሳሳይ ጥያቄ
curl 'http://127.0.0.1:8787/fetch'

# በ JSPI እና connect() ወደ የአካባቢ 19999 ፖርት TCP echo ግብረ መገኛ ጥያቄ
curl 'http://127.0.0.1:8787/tcp'

# በ TCP ወደ example.com:80 ወጥ HTTP/1.0 ጥያቄ ማስተላለፍ
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

የግብይት ኮድም ወደ <https://mooncf-app.5kk.workers.dev/> ተጫንቷል፤ በላይ ተጠቀሱት ትእዛዞች ውስጥ ያለውን `http://127.0.0.1:8787` በመስመር ላይ ንጥረ ነገር ቦታ በመተካት ወዲያውኑ ማግኘት ይቻላል (በመስመር ላይ የTCP ገደቦችን በደረጃ 4 ይመልከቱ)።

### ደረጃ 2፡ የግላስ ንጽጽፋት ዜሮ ምዝገባ (JS String Builtins)

JS String Builtins ሳይኖር፣ JS እና Wasm መካከል ግላስ ንጽጽፋት መለዋዋጫ በገማ ውሂብ በመግባት ኮድ መቀየር እና ምዝገባ ያስፈልጋል። ይህ ባህሪያ ሲገጠመት፣ የ MoonBit `String` በቀጥታ የ V8 ንፁ JS ግላስ ንጽጽፋት መግለጫ ይመሰክራል፤ ፋንክሽን መለክዎችን ማስተላለፍ፣ ምላሽ እና ግላስ ንጽጽፋት መገጣጠም በገማ ውሂብ ምዝገባን ደግሞ አያሳዩም።

የሥሩት ጥቅል አማራጭ ፋይል `src/moon.pkg` ከታች እንደ ሰጥታል፡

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

`foreign_library` ሥሩት ጥቅል ለአስተባኩ የሚጠራ ሥነ ጥቅል ሞዱል እንደሚገነባ ያሳያል። ንጽ ጥቅሎች `src/text/moon.pkg`፣ `src/fetch/moon.pkg` እና `src/tcp/moon.pkg` እንደ `pkgtype(kind: "library")` ተጠቅለተው፣ ተመሳሳይ `wasm-gc` መገጣጠሚያ አማራጮች ተቀርጠዋል።

`src/app.mbt` `#export_name(...)` በመጠቀም የእግሳት ፋንክሽን ይለቃል፣ `src/text/text.mbt` ደግሞ ቀጥታ የመደብ ግላስ ንጽጽፋት ዘዴዎችን ይጠቀማል፡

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

`"Hello 世界 👋"` ሲገባ፣ `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` ይመልሳል። Emoji `👋` 2 የ UTF-16 ኮድ ክፍሎችን የሚይዝ ስለሆነ፣ `length()` `11` ይሆናል፣ በ Unicode ኮድ ነጥብ የሚቆጠር `char_length()` ደግሞ `10` ይሆናል፣ `rev()` እንኳን ፍራንክ ዝምድናዎችን አያፈነግፍም።

የአስተባኩ ወገን በ `workerd.capnp` ውስጥ የአገናኝነት ምልክት ግዣ መግባት ያለበታል፡

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

ዚህ ምልክት ሳይኖር፣ `workerd` `wasm:js-string`ን የተለመደ import ፍለጋ እንደሆነ በማስቀመጥ ምላጭ ፍጠር ይጥፋል።

በ `lib/wasm.js` `_build/mooncf.wasm`ን በመተንተን ሁሉንም ጋላ import ያዩ፡

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants፡ 18 የግላስ ንጽጽፋት ቋሚዎች global
```

በ `workerd` ራንታይም ላይ `GET /`ን ሲጎብኝ፣ `WebAssembly.Module.imports()` `env` ብቻ ይመልሳል፣ builtins እና ግላስ ንጽጽፋት ቋሚዎች በ embedder ቀጥተው ተደርገው ስለሆነ ነው።

### ደረጃ 3፡ ተመሳሳይ `fetch` (JSPI)

`moonbitlang/core/async` ለሕጂ `wasm-gc` የክስተት ግጥም ስርጭት የለውም፤ ቀጥተው `@async.sleep`ን ሲደርጉ `sleep() is unimplemented on WASM backend` ይታወቃል። ይህ ፕሮጀክት JSPIን ለተመሳሳይ I/O ይጠቀማል፡ የ MoonBit ወገን ጋላ ፋንክሽን ጽሑፍ ይወጣል፣ በጠብቀው ጊዜ V8 የ Wasm ጥያቄ መደብን ያቆማል እና ይመልሰዋል።

በመጀመሪያ በ `src/fetch/fetch.mbt` ውስጥ የሁስት ገባ ፈንክሽን `env.fetch` በተመጣጣኝ ምልክት ይግለጹ፦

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

ቀጥሎ በ `src/worker/wasm.js` ሁለቱንም በኩል JSPI ግድፈት ያዘጋጁ። ከተመጣጣኝ ገባዎችን በ `WebAssembly.Suspending` ይጋፈሉ፣ ከተመጣጣኝ መግቢያዎችን ደግሞ በ `WebAssembly.promising` ለ `Promise` የሚመልስ ፈንክሽን ይሻሁ፦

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

የመቆምና የመመለስ ሂደትን ለማረጋገጥ፣ `src/worker/upstream.js` `await scheduler.wait(ms)` በመጠቀም እውነተኛ ከተመጣጣኝ መዘጋጀት ይፍጠራል፦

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

`/fetch?path=/delay?ms=300&text=...` ሲጠይቅ፣ V8 በ `fetchSummary` በኩል ወደ Wasm ይገባል፤ `host_fetch` ሲጠበቅ `Suspending` ገባ ሲገኝ የቀድሞ ስታክ ፍሬም ይቆማል፤ `upstream.js` መልስ ሲመለስ V8 ስታክ ፍሬምን ይመልሳል፣ `summarize` ሂደትን ይቀጥላል እና በመጨረሻ `Promise` ይረጋግጣል።

### 4ኛው ካላሻ፦ ነገ ሳህሎ TCP (`cloudflare:sockets`)

የሄደ TCP ሳህሎ ተመሳሳይ JSPI ሜካኒዝም ይጠቀማል። `src/tcp/tcp.mbt` `host_tcp` ገባን ይግለጻል፣ የመጀመሪያውን 64 ቁምፊዎችን ተቀርፆ ማጠቃለያ ይመልሳል፦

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

`src/worker/tcp.js` የ Cloudflare Workers `connect()` በመጠቀም ግንኙነት ይገነባል እና ስትሪም ዳታን ይነበባል/ይጽፋል፣ በአንድ ንባብ ከፍተኛ ደረጃ `MAX_BYTES = 65536` ሲሆን፣ በመጨረሻም በ `finally` ውስጥ ሶክት ይዘጋል፦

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

`src/worker/wasm.js` `tcpExchange` ላይ `try/catch` ጨምሯል፣ የግንኙነት ችግር ሲጋጭ ለ MoonBit `"TCP_ERROR: <የህጻት መልዕክት>"` ይመልሳል።

በአካባቢ ሥራ ጊዜ `workerd` ውጤታዊ ማገናኛ (loopback) እና አውታቱን ማግኘት ይፈልጋል። `workerd.capnp` `internet` አገልግሎትን አስገንጣቋል፦

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

የተያዘው `lib/tcp-server.js` በ `127.0.0.1:19999` ላይ ይጠባባቃል፣ ዳታ ሲደርስ `"echo:" + payload` ተመላሽ ይጽፋል እና ግንኙነቱን ይዘጋል። በአካባቢ ልዩ `workerd` ስር `/tcp` ሙከራዎች ሁሉ ተሳክተዋል፤ የቀድሞ ሙከራ ገበያ Cloudflare በኩል `connect()` ሲተገበር `TCP_ERROR: proxy request failed` ይመልሳል፣ ስለዚህ `./dist.js` በመጀመሪያ የአውታቱ TCP ማረጋገጫ ያስቀምጣል፣ በ `CF_TEST_TCP=1 ./dist.js` ግን በግላዊነት መሥራት ይቻላል።

### 5ኛው ካላሻ፦ ውፍረት ማሻሻል (`moon-wasm-opt`)

`lib/build.js` `release` ማጠቃለል ከፍጸረ በኋላ የ MoonBit መሣሪያ ሰብ ላይ ተጭቶ ያገኛል `moon-wasm-opt` (Binaryen 125)ን ለጣን ማሻሻል ይጠራል፦

| ደረጃ | መጠን |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB ቀነሰ፣ 35.9% መቀነስ) |
| በ Brotli ከተጭነ በኋላ | `1.8 KB` |

የተጠቀመው ተነሳሽ እንደሚከተለው ነው፦

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

ፓራሜተር አገልጋይነቶች በሦስት ቡድኖች ይከፋፈላሉ፦

- `--enable-gc --enable-reference-types --enable-multivalue`፦ WasmGC፣ ማድረሻ አይነቶች እና ብዙ መልስ ድጋፍ ይክፈታል።
- `-O4 --converge`፦ ከፍተኛ ደረጃ ማሻሻል እና ውፍረት እስከማለፋ ድረስ ለዋልታ።
- `--strip-debug --strip-producers --strip-target-features`፦ የፈተና መረጃ እና ክሪያ-ጊዜ ሜታዳታ ክፍሎችን ያስወግዳል።

ሁለት ዓይነት ፓስ አይጠቀሙም፦ `--gto` / `--remove-unused-types` / `--type-merging` `--closed-world` ግምት ይፈልጋሉ፣ ከሁስት `imports` ጋር ያሉ ሊብረሪ ሞገዶችን ይጥፋሉ፤ `--minify-imports` የገባ ስሞችን ይቀይራል፣ `workerd` ሞገድ እና ውስጣዊ ግንኙነት ውል ስርዓትን ይጥፋል።

### 6ኛው ካላሻ፦ መንገድ፣ ሙከራ እና አቅርቦት

#### HTTP መንገዶች

| ዘዴ | መንገድ | መግለጫ |
| --- | --- | --- |
| `GET` | `/` | ጊዜ-ሥራ፣ wasm ውጤቶች እና JSPI ድጋፍ መረጃ |
| `GET` | `/hello?name=World` | ጆጉር ወደ MoonBit ሲላክ እና ከመታመን በኋላ ይመልሳል |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 ርዝመት፣ ኮድ ነጥቦች ብዛት፣ ለመጀመሪያ ምልክት፣ የቀድሞ 3 ምልክቶች፣ መገጣጠም ውጤት |
| `POST` | `/echo` | የጠያቂ ጆጉር ለውጣ-መልስ (ከ POST ሌላ `405` ይመልሳል) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit በ JSPI በኩል የከፍተኛ `UPSTREAM.fetch` ይጠራል |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit በ JSPI በኩል `cloudflare:sockets` ይጠራል |
| ሌሎች | ሌሎች መንገዶች | `404` `{ error: "not_found" }` ይመልሳል |

#### ራስ-ራሽ ሙከራ እና አቅርቦት

`./test.js` በቅደም ተከተል ሦስት ደረጃ ማረጋገጫዎችን ያጠናክራል፦ ማሰራት እና ውፍረት መቀነስን ማረጋገጥ፣ `wasm:js-string` 5 ውጤቶችን እና `wasm:js/string-constants` ቋሚዎችን ጠንቀቅ ት፣ `workerd` እና አካባቢ TCP echo አገልግሎትን በማቅረብ `lib/cases.js` ውስጥ ያሉ ሁሉንም HTTP/JSPI/TCP ሁኔታዎች ማረጋገጥ።

የአውታቱ አቅርቦት በ `./dist.js` እና `lib/cloudflare.js` በቀጥታ Cloudflare Workers REST API v4ን በመጠቀም ይጠናከራል፣ `wrangler` መጫንት አያስፈልግም። ከአቅርቦት በፊት በ `~/.config/token/cf.js` (ወይም በ `CF_CONFIG` የተወሰነ መንገድ) `CF_ID` እና `CF_TOKEN` ይውሰዱ፦

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "ለ Workers ማስተኛ ፈቃድ ያለው API Token";
```

`./dist.js` ከተሠራ በኋላ፣ ስክሪፑ `.wasm`ን እንደገና ይጣጥፋል እና ያሻግራል፣ `mooncf-upstream` እና `mooncf-app`ን ያቀርባል፣ `UPSTREAM`ን ያጣጥፋል፣ ለሁለቱም `workers.dev` ንዑስ ዶሜይኖችን ይጭናል፣ ከዚያም ለንቅ አድራሻ `onlineCases` ምርጫ ያካሂዳል።

#### የተለመዱ ትዕዛዞች

| ትዕዛዝ | መግለጫ |
| --- | --- |
| `bun install` | ጥገኝነቶችን መጫን (`workerd`ን ጨምሮ) |
| `./build.js` | ገንባታ፣ ማሻገር እና `.wasm` ከፍተኛነት እና የBrotli መጠን ማውጣት |
| `./test.js` | ገንባታ፣ ሲታቲክ imports እና ዝቅተኛ ስምምነት ፈተናዎችን መስኪ |
| `./dev.js` | ዝቅተኛ `workerd` (`127.0.0.1:8787`) እና TCP echo አገልግሎት (`127.0.0.1:19999`) መነባብር |
| `./dist.js` | ወደ Cloudflare ማቅረብ እና ንቅ ምርጫ ማካሄድ |
| `CF_TEST_TCP=1 ./dist.js` | ማቅረብ እና ገዢ ንቅ TCP ምርጫ ማካሄድ |

## አምስት፣ የቀጣይ ዕርወታ ፕላን

የአሁኑ ፕሮጀክት `wasm-gc`፣ JS String Builtins፣ JSPI እና `cloudflare:sockets` እርስ በእርስ መሠራትን አረጋግጦታል፤ ቀጣይ ዕርወታ ፕላን በእነዚህ ላይ ሠሪሞ ላይ አንድ ዘርፊ የሆነ PostgreSQL እና Redis ክሊየንት ማኑኋራ ማጠጋጋ።

1. **የባይት ፍሰት የማድረስ ንብረት (`mooncf/socket`)**: የአሁኑ ሁን ጊዜ ጽሑፍ ጥያቄን ለረጅም ጊዜ የሚቆይ ባይነሪ ባይት ፍሰት (`Bytes` / `Uint8Array`) ለማንበብ እና ለጻፍ በዚያም፣ `secureTransport: "off" | "on" | "starttls"`፣ `socket.startTls()` ወደ ላይ ማለፍ እና ጊዜ መሻገፍት ይፈታል።
2. **Redis ክሊየንት (`mooncf/redis`)**: በንጹህ MoonBit RESP2 / RESP3 ፍሰት ትንታኔ እና ምልክታ ማጠጋጋ፣ `AUTH` / `HELLO`፣ ብዙ የሚጠቀሙ KV/Hash/List/ZSet ትዕዛዞች፣ Pipeline እና `MULTI` / `EXEC` ይፈታል።
3. **PostgreSQL ክሊየንት (`mooncf/pg`)**: በንጹህ MoonBit Wire Protocol v3 ማጠጋጋ፣ `SSLRequest`፣ `StartupMessage`፣ Cleartext / MD5 / SCRAM-SHA-256 ማረጋገጥ፣ Simple/Extended Query ፓራሜትራይዝድ ጥያቄዎች፣ ግብረ-መረጃ እና የተለመዱ ዓይነቶች ውግጥ ይገኛል።

## ስድስት፣ ማጣቀሻ

- [የMoonBit ገዓጋ ማሺንፍ ማስታወቂያ፡ የJS String Builtins ድጋፍ መግለጫ](https://www.moonbitlang.com/blog/js-string-builtins)
- [የMoonBit ገዓጋ ማሺንፍ ማስታወቂያ](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC ግምት ማከፋፈያ](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins ግምት](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) ግምት](https://github.com/WebAssembly/js-promise-integration)
- [V8 ገዓጋ ማሺንፍ ማስታወቂያ፡ የWebAssembly JSPI APIን ማቅረብ](https://v8.dev/blog/jspi)
- [Cloudflare workerd ክፍት ሀሳብ ማከፋፈያ](https://github.com/cloudflare/workerd)
- [የCloudflare Workers ማስታወቂያ፡ TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [የCloudflare Workers ማስታወቂያ፡ Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [የmooncf ንቅ ማሳያ አድራሻ](https://mooncf-app.5kk.workers.dev/)
