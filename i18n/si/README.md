# mooncf

මුන්බිට් `wasm-gc` සහ ස්වාධීන `workerd` හි අවම පුරුදු ව්‍යාපෘතියක්. දැනට HTTP මාර්ගසංයුතුව, JS String Builtins zero-copy වාක්‍යාන්ක, JSPI අසමකාලීය `fetch` සහ `cloudflare:sockets` TCP සම්බන්ධතා සාර්ථකව ධාවනය වෙයි; හොදාන කළ පසු `.wasm` ප්‍රමාණය 4.0 KB (Brotli සම්පීඩනයෙන් පසු 1.8 KB) වේ.

මෙම පාදක රේඛාව මත, ව්‍යාපෘතියේ ඊළඟ පියවර Cloudflare `connect()` ආවරණය ඇසුරින් මුන්බිට් `wasm-gc` සඳහා PostgreSQL (Wire Protocol v3) සහ Redis (RESP2 / RESP3) ප්‍රභේදක සම්බන්ධතා පුස්තකාල සංවිධිනම් කිරීම වේ.

## 1. පසුබිම

Cloudflare Workers සහ එහි විවෘත මූලාග්‍ර සම්කාලක `workerd` V8 Isolates මත ධාවනය වන අතර, ස්ක්‍රිප්ට් පෑක්ක ප්‍රමාණය සහ සිතේ ආරම්භ කාලය සඳහා දැඩි සීමාවන් තිබේ. එවැනි පරිසරයක් තුළ JavaScript නොවන භාෂාවක් හඳුන්වා දීම, පෙර මුලිකව ත්‍රිවිධ කරුණු මත අසාර්ථක විය:

- **සම්කාලක ප්‍රමාණය**: GC සහිත භාෂා (උදා: Go) සාමාන්‍යයෙන් සම්කාලක සහ GC එකට `.wasm` තුළ ඇතුළත් කරන අතර, ප්‍රමාණය බොහෝ MB දක්වා යා හැක; Rust ප්‍රමාණය කුඩා වුවත්, ව්‍යාපාරික තර්මාවල හිමියන් සහ `wasm-bindgen` glue code ආකාරයන් සැලකිල්ලට ගත යුතුය.
- **වාක්‍යාන්ක codec පිරිවැය**: සම්ප්‍රදායික Wasm හි native වාක්‍යාන්ක වර්ගයක් නැත, JS සහ Wasm අතර සෑම වාක්‍යාන්ක ප්‍රවාහනයක් සඳහා රේඛීය ස්මෘතියේ UTF-8 / UTF-16 හැරවීම සහ ස්මෘති පිටපත්කිරීම කළ යුතුය.
- **අසමකාලීය I/O ගැලපීම**: ප්‍රමුඛ තර්මාව `fetch` සහ ජාල සම්බන්ධතා මත විශාල ලෙස පරිබාහී වන අතර, සම්ප්‍රදායික සමකාලීය Wasm JS `Promise` සඳහා wait කරනු නොහැක, Asyncify instrumentation භාවිතයෙන් නිපුණ ව්‍යුහයේ ප්‍රමාණය වැඩි වේ.

මුන්බිට් සහ WebAssembly ලක්ෂණ තුන මෙම ත්‍රිවිධ ගැටලු එකවර විසඳයි:

- **WasmGC**: වස්තු layout සහ GC සෘජුවම host V8 engine ට පත් කරන අතර, `.wasm` තුළ runtime එකතු කිරීම අවශ්‍ය නොවේ.
- **JS String Builtins**: `wasm:js-string` සහ `wasm:js/string-constants` මඟින්, මුන්බිට් `String` V8 හි JS වාක්‍යාන්ක වස්තුවට සෘජුවම අනුරූප වන අතර, zero-copy පරාමිතී සහ return සාර්ථක කරයි.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` සහ `WebAssembly.promising` මඟින්, V8 Wasm call stack suspend සහ resume කරන අතර, මුන්බිට් සාමාන්‍ය සමකාලීය syntax වලින් host async API කෘත්‍රිම කළ හැක.

මුල් කාලීන `workerd` static `.wasm` modules ඔව්වුතුමින් JS String Builtins සඳහා අවශ්‍ය compilation options සපයා නොතබූ අතර, `wasm:js-string` සහිත modules instantiation අසාර්ථක විය. නව `workerd` (මෙම ලිපියේ verify කළ version `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` compatibility flag එකතු කර, ඒ සමඟම native JSPI සපයයි, මෙම combination දෛලීක සහ production ලෙස full ප්‍රමාණයෙන් run විය හැකිවේ.

## 2. ඉලක්ක

1. සෘජුවම decompose සහ reuse කළ හැකි මුන්බිට් `wasm-gc` + `workerd` අවම ව්‍යාපෘති template එකක් සපයයි.
2. ASCII, චීන සහ Emoji surrogate pairs වල `JS String Builtins` zero-copy interoperability පරීක්ෂා කරයි.
3. JSPI bridge මඟින් async `fetch` සහ `cloudflare:sockets` outbound TCP සම්බන්ධතා පරීක්ෂා කරයි.
4. `moon-wasm-opt` size trimming parameters, දෛලීක automated testing සහ Cloudflare API publish scripts සපයන අතර, පසුකාලීන PostgreSQL / Redis connection library wrapping සඳහා foundation එකක් සකසයි.

## 3. ව්‍යුහය සහ toolchain

### කෝල සම්බන්ධතා

```mermaid
flowchart TD
    Client["HTTP Client (curl / බ්‍රාව්සරය)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP පෙළවීම"]
        WasmJS["src/worker/wasm.js — JSPI වැස්වීම (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"අප්‍රදාන කෝල ෆංක්ෂන"| WasmJS
        WasmJS <-->|"ශුන්‍ය පිටපත් String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI අවහිර/පුනර්ගත)"| Upstream
        Wasm -.->|"env.tcp (JSPI අවහිර/පුනර්ගත)"| TcpJS
    end

    TcpJS -->|"connect() විදූර්ත TCP"| TcpSrv["TCP සේවා (127.0.0.1:19999 / පොදු නෙට්වර්ක්)"]
```

`index.js` ඉල්ලීම් ලබා ගැනීම සහ පෙළවීම වර්ග කිරීම වගබලයි, `wasm.js` `.wasm` උදාහරණ කිරීම සහ JSPI මගින් අසමමිතික හැකියා දැමුණුම් කරයි, අකුරු දම් පැළැන් සැකසීම සහ ප්‍රතිඵල ගොඩනැගීම `_build/mooncf.wasm` තුළ සිදු වේ.

### දෙසු ලැයිස්තුව

**MoonBit මූලාශ්‍ර කේතය (`src/`)**

- `src/moon.pkg`：මූල පැකිජ සැකසුම, `foreign_library` ප්‍රභේදය සහ `wasm-gc` ලිංක් විකල්ප ප්‍රකාශ කරයි
- `src/app.mbt`：`hello` / `analyze` / `fetch_summary` / `tcp_exchange` අප්‍රදාන කරයි
- `src/text/`：`text.mbt` සහ `moon.pkg`, අකුරු දම් පැළැන් එකතු කිරීම සහ Unicode විශ්ලේෂණය
- `src/fetch/`：`fetch.mbt` සහ `moon.pkg`, `env.fetch` ඇතුල් කර ප්‍රතිචාර සාරාංශය ප්‍රතිදානය කරයි
- `src/tcp/`：`tcp.mbt` සහ `moon.pkg`، `env.tcp` import කර TCP ප්‍රතිචාර සාරය ලබා දේ

**Worker හෝස්ට් ස්තරය (`src/worker/`)**

- `src/worker/index.js`：`workerd` ප්‍රවේශය සහ HTTP පෙරදිග
- `src/worker/wasm.js`：wasm උදාහරණයක් නිර්මාණය කර, JSPI මගින් `fetch` / `tcp` සුරකියි
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` කියවීම/ලියීම ක්‍රියාකාරීතාවය
- `src/worker/upstream.js`：`scheduler.wait()` ප්‍රමාදය සහිත ඉහළ දියුම Worker

**විනුගුණ සහ කේත (මූල අංවලය සහ `lib/`)**

- `workerd.capnp`：දේශීය ස්වාධීන `workerd` විනුගුණය
- `moon.mod`، `package.json`：MoonBit මොඩියුලය සහ Bun විශාලයාගත ලැයිස්තුව
- `build.js` / `lib/build.js`：MoonBit සංයුක්තය، `moon-wasm-opt` ස්කන්ධනය සහ Brotli ප්‍රමාණ සංඛ්‍යාතය
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：ස්ථාවර imports පරීක්ෂාව සහ `workerd` එකල පරීක්ෂාව
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：දේශීය `workerd` සහ TCP echo සේවාව ආරම්භය
- `dist.js` / `lib/cloudflare.js`：Cloudflare API හරහා Worker උපරිම කිරීම සහ සජීවී සත්‍යාපනය

### මෙවලම් දාමයේ අනුවේ

| මෙවලම | අනුවේ |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## හතර, පියවරෙන් පියවර ක්‍රියාත්මක කිරීම

### පියවර 1: ප්‍රථම ධාවනය

විශාලයාගතයන් ස්ථාපනය කළ පසු `./test.js` ධාවනය කර, දේශීය MoonBit, Bun සහ `workerd` ඔවුන් සියලුම සුමටව එකට ක්‍රියා කරන්නේ ද ස්ථිර කරන්න:

```sh
bun install
./test.js
```

පරීක්ෂාව ගලා යූ පසු ප්‍රතිචයනය පහත පරිදි:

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

අතින් විවිධ පෙරදිග ඉල්ලුම් කිරීමට අවශ්‍ය නම්, `./dev.js` ධාවනය කර දේශීය සේවාව ආරම්භ කරන්න. මෙම කේතය `127.0.0.1:8787` (HTTP) සහ `127.0.0.1:19999` (TCP echo) දෙකම එකවර නිරීක්ෂණය කරයි:

```sh
./dev.js
```

පසුව `curl` මගින් අතුරුමුහුණත සත්‍යාපනය කළ හැකියි:

```sh
# ධාවනය, ප්‍රතින්තර් කළ ශ්‍රේණි සහ JSPI සහාය අවස්ථාව
curl http://127.0.0.1:8787/

# චීන පරාමිතියක් ගෙනයන විට, සාදෘශ්‍ය වචන මාලාවක් ආපසු ලැබේ
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, චීන සහ Emoji මිශ්‍රිත පාඨ මාලා විශ්ලේෂණය
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST බහු-පේළි පාඨ මාලා ආපසු ගමන
curl -X POST --data-binary 'line1
ආයුබෝ 👋' http://127.0.0.1:8787/echo

# JSPI හරහා අසමාන්‍ය ඉහළ දියුම ප්‍රමාද අතුරුමුහුණත ඉල්ලුම
curl 'http://127.0.0.1:8787/fetch'

# JSPI සහ connect() හරහා දේශීය 19999 වරාය TCP echo සේවාව ඉල්ලුම
curl 'http://127.0.0.1:8787/tcp'

# TCP හරහා example.com:80 ට මූලික HTTP/1.0 ඉල්ලුමක් යවන්න
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

ගිතියොය කේතය <https://mooncf-app.5kk.workers.dev/> හි ද ඉහළ දියුම් කළ අතර, ඉහත අවධානාගතවිච්චිතාව වල `http://127.0.0.1:8787` ආදේශය සජීවී ලිපිනයක් ලෙස ආදේශය කළ විට සෘජුවම ප්‍රවේශය කළ හැකියි (සජීවී TCP සීමා පියවර 4 මගින් බලන්න).

### පියවර 2: පාඨ මාලා ශුන්‍ය පිටපත් (JS String Builtins)

JS String Builtins නොමැති විට, JS සහ Wasm අතර පාඨ මාලා හුවමාරුව රේඛීය මතකය හරහා කෝඩිං පරිවර්තනය සහ පිටපත් කිරීම අවශ්‍ය වේ. මෙම විශේෂගුණය අක්‍රිය කළ විට, MoonBit හි `String` සෘජුවම V8 හි මූලික JS පාඨ මාලා ආශ්‍රිතයට අනුවේ. ශ්‍රේණි පරාමිතිය, ආපසු ලැබෙන ද්‍රව්‍ය සහ පාඨ මාලා සම්බන්ධතාවය සියලුම රේඛීය මතකය පිටපත් නොකරයි.

මූල පැකේජ විනුගුණ පරිපූරකය `src/moon.pkg` පහත පරිදි:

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

`foreign_library` යනු මූල පැකේජය හෝස්ට් භාවිතය සඳහා ලියියුතු මොඩියුලයක් ලෙස සංයුක්ත වේ යැයි අදහස් කරයි. උප-පැකේජ `src/text/moon.pkg`, `src/fetch/moon.pkg` සහ `src/tcp/moon.pkg` `pkgtype(kind: "library")` ලෙස ප්‍රකාශ කර ඇති අතර, අනුරූප `wasm-gc` සංයෝජන විකල්ප විනුගුණ කර ඇත.

`src/app.mbt` `#export_name(...)` භාවිතයෙන් ප්‍රවේශ ශ්‍රේණිය ප්‍රතින්තර් කරයි, `src/text/text.mbt` සෘජුවම ප්‍රමිත පාඨ මාලා විෂය භාවිතා කරයි:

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

`"Hello 世界 👋"` ගෙනයන විට, `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` ආපසු ලබා දේ. Emoji `👋` UTF-16 කෝඩ් ඒකක 2ක් ගනී, එබැවින් `length()` `11` වන අතර, Unicode කෝඩ් ස්ථාන අනුව සංඛ්‍යාන කිරන `char_length()` `10` වේ, `rev()` ආශ්‍රිත යුගල බිඳ නොමැත.

හෝස්ට් පැති ගතිවශයෙන් `workerd.capnp` හි අනුරූපතාවය ආලේපනයක් විවෘත කළ යුතුය:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

මෙම ආලේපනය නොමැති නම්, `workerd` `wasm:js-string` සාමාන්‍ය import සොයුමක් ලෙස සලකයි, උදාහරණයක් ලෙස අර්ජයට අගයන්න.

`lib/wasm.js` මගින් `_build/mooncf.wasm` විශ්ලේෂණය කිරීමෙන් සියලුම ස්ථාවර imports දිස් වේ:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: පාඨ මාලා නියත 18ක් global
```

`workerd` ධාවනයේදී `GET /` ප්‍රවේශයේදී, `WebAssembly.Module.imports()` `env` පමණක් ආපසු ලබා දේ, builtins සහ පාඨ මාලා නියත embedder මගින් සෘජුවම ආලේපනය කර ඇති බැවින්.

### පියවර 3: අසමාන්‍ය `fetch` (JSPI)

`moonbitlang/core/async` මේ අදහටත් `wasm-gc` සිද්ධි චක්‍ර අනුකරණයක් නොමැත, සෘජුවම `@async.sleep` කතුවාදය කිරීම `sleep() is unimplemented on WASM backend` ප්‍රතිචයනයක් ලබා දේ. මෙම ව්‍යාපෘතිය JSPI භාවිතයෙන් අසමාන්‍ය I/O ප්‍රවේශ කරයි: MoonBit පැති සමාන්‍ය ශ්‍රේණි ලේඛන ශෛලියේ රැඳී සිටින අතර, රැඳී සිටින භාගයේදී V8 Wasm කතුවාද අභිලක්ෂණය තාවකාලිකව විවෘත කොට යළි ආරම්භ කරයි.

මුලින්ම `src/fetch/fetch.mbt` ලේඛනයේ සමකාලීන අත්සනකින් හෝස්ට් ආදාන කාර්යාචාර්‍යය `env.fetch` ප්‍රකාශ කරන්න:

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

ඉන්පසු `src/worker/wasm.js` තුළ දෙපැත්තටම JSPI ඇලවුම් සකසන්න: අසමකාලීන ආදානයන් `WebAssembly.Suspending` ඔස්සෙන් ආවරණය කරන්න, අසමකාලීන ඇවිදිම් ලක්ෂ්‍ය `WebAssembly.promising` මගින් `Promise` ප්‍රතිදානය කරන කාර්යාචාර්‍ය ලෙස රැදීයන්න:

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

සස්පෙන්ඩ් සහ ප්‍රතිස්ථාපන ක්‍රියාවලිය පරීක්ෂා කිරීමට, `src/worker/upstream.js` සැබෑ අසමකාලීන ප්‍රමාදයක් සාදන ආකාරයට `await scheduler.wait(ms)` භාවිතා කරයි:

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

`/fetch?path=/delay?ms=300&text=...` ඉල්ලීමක් යන විට, V8 `fetchSummary` ඔස්සේ Wasm වෙත පුරුදුයි; `host_fetch` කාර්යාචාර්‍යය ආදානය වී `Suspending` ආදානයට ගිය විට දැනට පවතින තැටි තට්ටුව සස්පෙන්ඩ් කරයි. `upstream.js` ප්‍රතිඵලය ප්‍රතිදානය වූ පසු V8 තැටි තට්ටුව නැවත ආරම්භ කර `summarize` ක්‍රියාත්මක කර අවසානයේ `Promise` ඉටු කරයි.

### පියවර 4: නිදහස් TCP (`cloudflare:sockets`)

පිටතට යන TCP එකම JSPI යුක්තිය නැවත භාවිතා කරයි. `src/tcp/tcp.mbt` හි `host_tcp` ආදානය ප්‍රකාශ කර, ප්‍රථම අක්ෂර 64 කපා සාරාංශයක් ප්‍රතිදානය කරයි:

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

`src/worker/tcp.js` Cloudflare Workers හි `connect()` ආයාචනා කර සම්බන්ධතාවයක් සාදා දත්ත කියවයි/ලියයි; එකට කියවීමේ ඉහළම සීමාව `MAX_BYTES = 65536` වන අතර අවසානයේ `finally` තුළ socket අවසන් කරයි:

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

`src/worker/wasm.js` හි `tcpExchange` වටා `try/catch` එකතු කර ඇත; සම්බන්ධතා දෝෂයක් හමුවූ විට MoonBit වෙත `"TCP_ERROR: <දෝෂ තොරතුරු>"` ප්‍රතිදානය කරයි.

ස්ථානීය ක්‍රියාත්මක කිරීමට `workerd` ස්ථානීය loopback සහ ජාලයට ප්‍රවේශය සහාය විය යුතුය. `workerd.capnp` හි `internet` සේවායෝගිතාව සකසා ඇත:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

අනුබද්ධ `lib/tcp-server.js` `127.0.0.1:19999` අපේක්ෂා කර, දත්ත ලැබුණු පසු `"echo:" + payload` ප්‍රතිලිඛනා කර සම්බන්ධතාවය අවසන් කරයි. ස්ථානීය තනි `workerd` යටතේ `/tcp` පරීක්ෂා සියල්ල සාර්ථකයි; දැනට ඇති පරීක්ෂණ ගිණුම Cloudflare ජීවමාන්‍ය පරිසරයේ `connect()` ක්‍රියාත්මක කළ විට `TCP_ERROR: proxy request failed` ආපසු එන බැවින්, `./dist.js` මෙයින් ප්‍රථමෙන් ජීවමාන්‍ය TCP සත්‍යාපනය ඉවත් කරයි; `CF_TEST_TCP=1 ./dist.js` මගින් බලගැන්විල්ලෙන් ක්‍රියාත්මක කළ හැක.

### පියවර 5: ප්‍රමාණය අඩු කිරීම (`moon-wasm-opt`)

`lib/build.js` `release` සංයෝජනයෙන් පසු MoonBit උරුම මාධ්‍යයේ අන්තර්ගත `moon-wasm-opt` (Binaryen 125) භාවිතයෙන් දෙවන වරට optimal කරයි:

| අදියර | ප්‍රමාණය |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (KB 2.2 කින් අඩු, අඩුව %35.9) |
| Brotli සම්පීඩනයෙන් පසු | `1.8 KB` |

භාවිතා කරන අණ පහත පරිදි වේ:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

පරාමිති භාවිතයන් කාණ්ඩ තුනකට බෙදේ:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, ආශ්‍රේය ආකෘති සහ බහු ප්‍රතිදාන සහාය සක්‍රීය කරයි.
- `-O4 --converge`: ඉහළම මට්ටමේ optimal කිරීම; ප්‍රමාණය වෙනස් නොවන තෙක් අවරෝපණ.
- `--strip-debug --strip-producers --strip-target-features`: debug තොරතුරු සහ runtime-නොවන meta-data ඛණ්ඩ ඉවත් කරයි.

pass වර්ග දෙකක් සක්‍රීය කළ නොහැක: `--gto` / `--remove-unused-types` / `--type-merging` සඳහා `--closed-world` උපකල්පනය අවශ්‍ය වන අතර, හෝස්ට් `imports` ඇති library ඛණ්ඩ විනාශ වේ; `--minify-imports` ආදාන නම නැවත ලියා `workerd` හි module සහ built-in binding සම්මත බිඳ වැටේ.

### පියවර 6: රූටිං, පරීක්ෂා සහ භාවිතයට මුදාහැරීම

#### HTTP රූටිං

| ක්‍රම | මාවත | විස්තර |
| --- | --- | --- |
| `GET` | `/` | runtime, wasm exports සහ JSPI සහාය තොරතුරු |
| `GET` | `/hello?name=World` | string MoonBit වෙත ගෙන ගොස් අයුරුමාරු සම්මිලනය කර ප්‍රතිදානය |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 දිග, code point ගණන, ප්‍රථම අක්ෂරය, අක්ෂර 3, පෙරළුණි |
| `POST` | `/echo` | ඉල්ලුමේ දේහ string round-trip (POST නොවන අවස්ථාවල `405` ප්‍රතිදානය) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI ඔස්සේ upstream `UPSTREAM.fetch` ආයාචනා කරයි |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI ඔස්සේ `cloudflare:sockets` ආයාචනා කරයි |
| අනෙක් | අනෙක් මාර්ග | `404` `{ error: "not_found" }` ප්‍රතිදානය |

#### ස්වයංක්‍රීය පරීක්ෂා සහ භාවිතයට මුදාහැරීම

`./test.js` පියවර තුනකින් පිළිපිළි සත්‍යාපනය කරයි: build කර ප්‍රමාණය අඩුව සත්‍යාපනය, `wasm:js-string` exports 5ක් සහ `wasm:js/string-constants` නියත static check, `workerd` සහ ස්ථානීය TCP echo සේවය ස්ථාපනය කර `lib/cases.js` හි HTTP/JSPI/TCP උපයෝග සියල්ල ආරක්ෂිත.

ජීවමාන්‍ය deployment `./dist.js` සහ `lib/cloudflare.js` Cloudflare Workers REST API v4 සෘජුව ආයාචනා කිරීමෙන් සිදු වේ; `wrangler` ස්ථාපනය කිරීම අවශ්‍ය නොවේ. Deployment කිරීමට පෙර `~/.config/token/cf.js` (හෝ `CF_CONFIG` මගින් දැක්වූ පිහිටුම) හි `CF_ID` සහ `CF_TOKEN` export කරන්න:

```js
export const CF_ID = "Cloudflare Account ID";
`export const CF_TOKEN = "Workers සංස්කරණ අවසර සහිත API Token";`
```

`./dist.js` ධාවනය කළ පසු, script එක `.wasm` නැවත compile කර optimize කිරීම, `mooncf-upstream` සහ `mooncf-app` upload කර `UPSTREAM` bind කිරීම, දෙකෙහිම `workers.dev` subdomain enable කිරීම, ඉන්පසු production ලක්ෂ්‍යයට `onlineCases` validation ඩ්‍රවියමය කිරීම.

#### සාමාන්‍ය වින්‍යාස

| වින්‍යාසය | විස්තරය |
| --- | --- |
| `bun install` | අවශ්‍යතා install කිරීම (`workerd` ඇතුළුව) |
| `./build.js` | Build, optimize කර `.wasm` සහ Brotli ප්‍රමාණය output කිරීම |
| `./test.js` | Build, static imports සහ local integration tests ඩ්‍රවියමය කිරීම |
| `./dev.js` | local `workerd` (`127.0.0.1:8787`) සහ TCP echo සේවය (`127.0.0.1:19999`) start කිරීම |
| `./dist.js` | Cloudflare වෙත publish කර production validation ඩ්‍රවියමය කිරීම |
| `CF_TEST_TCP=1 ./dist.js` | Publish කර production TCP validation ප්‍රබන්ධිතව ඩ්‍රවියමය කිරීම |

## පහ, ඊළඟ පියවර සැලසුම

වර්තමාන project එක `wasm-gc`, JS String Builtins, JSPI සහ `cloudflare:sockets` එකිනෙකා සාද්‍රණය කරන ආකාරය validate කර ඇත. ඉදිරියේදී මෙම පදනම මත independent PostgreSQL සහ Redis client libraries බවට ability විස්තාරණය කිරීමේ සැලසුම ඇත:

1. **Byte stream transfer layer (`mooncf/socket`)**: වර්තමාන single text request එක long-lived binary byte stream (`Bytes` / `Uint8Array`) read/write bridge එකක් බවට පත් කිරීම, `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` upgrade සහ timeout handling සපයයි.
2. **Redis client (`mooncf/redis`)**: pure MoonBit මගින් RESP2 / RESP3 streaming parse සහ encode කිරීම, `AUTH` / `HELLO`, සාමාන්‍ය KV/Hash/List/ZSet commands, Pipeline සහ `MULTI` / `EXEC` සපයයි.
3. **PostgreSQL client (`mooncf/pg`)**: pure MoonBit මගින් Wire Protocol v3 implement කිරීම, `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 authentication, Simple/Extended Query parameterized queries, transactions සහ සාමාන්‍ය type decoding ඇතුළුව.

## සය, ඉදිරි විස්තාරණ

- [MoonBit official blog: JS String Builtins support විස්තරය](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit official documentation](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC proposal repository](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins proposal](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) proposal](https://github.com/WebAssembly/js-promise-integration)
- [V8 official blog: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd open source repository](https://github.com/cloudflare/workerd)
- [Cloudflare Workers documentation: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers documentation: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf අන්තර්ජාල demo ලකුණ](https://mooncf-app.5kk.workers.dev/)
