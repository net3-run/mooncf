# mooncf

Лоиҳаи минималии амалӣ барои MoonBit `wasm-gc` ва `workerd`-и мустақил. Ҳоло роҳгузории HTTP, сатрҳои бе нусхабардорӣ тавассути JS String Builtins, `fetch`-и асинхронӣ тавассути JSPI ва пайвастшавии TCP бо `cloudflare:sockets` муваффақона кор мекунанд; пас аз оптимизатсия ҳаҷми `.wasm` — 4.0 KB (пас аз фишурдани Brotli — 1.8 KB).

Дар асоси ин меъёр, қадами навбатии лоиҳа печондани китобхонаҳои аслии пайвастшавӣ ба PostgreSQL (Wire Protocol v3) ва Redis (RESP2 / RESP3) барои MoonBit `wasm-gc` тавассути `connect()`-и Cloudflare мебошад.

## I. Замина

Cloudflare Workers ва муҳити иҷроишии рамзи кушодаи он — `workerd` — дар изолятҳои V8 иҷро шуда, ба ҳаҷми бастаи скрипт ва вақти оғози сард маҳдудиятҳои қатъӣ доранд. Дар чунин муҳит ворид кардани забонҳои ғайри JavaScript то имрӯз асосан бо се мушкилӣ рӯ ба рӯ шудааст:

- **Ҳаҷми муҳити иҷро**: Забонҳои дорои ҷамъоварии партовҳо (масалан, Go) одатан муҳити иҷроро бо GC якҷоя ба `.wasm` мегузаронанд, ки ҳаҷмаш аксаран ба чанд MB мерасад; ҳаҷми Rust хурдтар аст, аммо дар мантиқи корӣ бояд масъалаҳои моликият ва коди пайвасткунандаи `wasm-bindgen` ҳал карда шаванд.
- **Хароҷоти рамзгузорӣ ва рамзкушоии сатрҳо**: Wasm-и анъанавӣ навъи аслии сатр надорад; ҳар бор ҳангоми ирсолу қабули сатрҳо байни JS ва Wasm дар хотираи хаттӣ табдили UTF-8 / UTF-16 ва нусхабардорӣ сурат мегирад.
- **Мутобиқсозии I/O-и асинхронӣ**: Мантиқи канорӣ ба таври васеъ ба `fetch` ва пайвастшавиҳои шабакавӣ такя мекунад. Wasm-и анъанавии синхронӣ наметавонад мустақиман интизори `Promise`-и JS бошад; иваз кардан бо воридкунии нуқтаҳои назорати Asyncify бошад, ҳаҷми файли баромадаро зиёд мекунад.

MoonBit ва се хусусияти WebAssembly ин се навъи мушкилиро якбора ҳал мекунанд:

- **WasmGC**: Ҷойгиршавии объектҳо ва ҷамъоварии партовҳо мустақиман ба муҳаррики V8-и мизбон супурда мешаванд; дигар зарурати ҷой додани муҳити иҷро дар `.wasm` вуҷуд надорад.
- **JS String Builtins**: Тавассути `wasm:js-string` ва `wasm:js/string-constants` навъи `String`-и MoonBit мустақиман ба объекти сатрии JS дар V8 мувофиқ карда мешавад, ки ирсолу қабули параметрҳо ва қиматҳои баргардондашударо бе нусхабардорӣ имкон медонад.
- **JSPI (JavaScript Promise Integration)**: Тавассути `WebAssembly.Suspending` ва `WebAssembly.promising`, V8 заминҷири иҷроиши Wasm-ро муваққатан меистонад ва баъд барқарор мекунад; дар натиҷа MoonBit метавонад API-ҳои асинхронии мизбонро бо навиштаҷурии одии синхронӣ фармоиш диҳад.

Дар версияҳои аввали `workerd` ҳангоми боркунии модули статикӣ `.wasm` параметрҳои компилатсияе, ки барои JS String Builtins лозим аст, интиқол дода намешуданд, ки боиси нокомии инициализатсияи модули дорои `wasm:js-string` мегардид. Версияи нави `workerd` (версияи санҷидашуда дар ин мақола — `workerd@1.20261216.1` / V8 `16.0.141.12`) аломати мутобиқати `wasm_esm_integration_builtins`-ро илова карда, ҳамзамон JSPI-ро ба таври аслӣ пешниҳод мекунад; ин имкон медиҳад, ки ин маҷмӯа ҳам дар муҳити маҳаллӣ ва ҳам дар сервери онлайн пурра иҷро шавад.

## II. Ҳадафҳо

1. Тақдим кардани қолаби минималии лоиҳаи MoonBit `wasm-gc` + `workerd`, ки метавонад мустақиман ҷудо ва дубора истифода шавад.
2. Санҷидани мубодилаи бе нусхабардорӣ бо `JS String Builtins` барои ASCII, чинӣ ва ҷуфтҳои алтернативии Emoji.
3. Санҷидани пайваст кардани `fetch`-и асинхронӣ ва пайвастшавии баромадаи TCP бо `cloudflare:sockets` тавассути JSPI.
4. Тақдим кардани параметрҳои коҳиши ҳаҷм барои `moon-wasm-opt`, санҷишҳои автоматии маҳаллӣ ва скрипти нашр тавассути Cloudflare API, то барои таҳияи минбаъдаи китобхонаҳои пайвастшавӣ ба PostgreSQL / Redis асос гузошта шавад.

## III. Сохтор ва занҷири абзорҳо

### Муносибати фармоишҳо

```mermaid
flowchart TD
    Client["HTTP Client (curl / браузер)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — роҳгузории HTTP"]
        WasmJS["src/worker/wasm.js — печондани JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"фармоиши функсияи содиршуда"| WasmJS
        WasmJS <-->|"String бе нусхабардорӣ (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (истанеъ/барқароркунии JSPI)"| Upstream
        Wasm -.->|"env.tcp (истанеъ/барқароркунии JSPI)"| TcpJS
    end

    TcpJS -->|"connect() — пайвастшавии TCP-и баромада"| TcpSrv["Хидмати TCP (127.0.0.1:19999 / шабакаи кушода)"]
```

`index.js` қабули дархостҳо ва тақсимоти роҳгузориҳоро ба уҳда дорад, `wasm.js` инициализатсияи `.wasm` ва пайваст кардани имкониятҳои асинхронӣ тавассути JSPI-ро анҷом медиҳад; коркарди сатрҳо ва ҷамъбаст кардани натиҷаҳо дар `_build/mooncf.wasm` иҷро мешаванд.

### Рӯйхати папкаҳо

**Рамзи манбаи MoonBit (`src/`)**

- `src/moon.pkg`: танзимоти бастаи реша, ки навъи `foreign_library` ва параметрҳои пайвасткунии `wasm-gc`-ро эълон мекунад
- `src/app.mbt`: содир кардани `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` ва `moon.pkg` — пайваст кардани сатрҳо ва таҳлили Unicode
- `src/fetch/`: `fetch.mbt` ва `moon.pkg` — ворид кардани `env.fetch` ва баргардондани ҷамъбасти ҷавоб
- `src/tcp/`: `tcp.mbt` ва `moon.pkg`, `env.tcp`-ро ворид мекунад ва хулосаи ҷавоби TCP-ро бармегардонад

**Қатти мизбони Worker (`src/worker/`)**

- `src/worker/index.js`: нуқтаи воридоти `workerd` ва маршрути HTTP
- `src/worker/wasm.js`: инстантатсияи `wasm`-ро анҷом мекунад ва бо JSPI `fetch` / `tcp`-ро пӯшида мекунад
- `src/worker/tcp.js`: иҷрои хондан ва навиштани `connect()`-и `cloudflare:sockets`
- `src/worker/upstream.js`: Worker-и болотарин бо таъхир аз `scheduler.wait()`

**Танзимот ва скриптҳо (директории асосӣ ва `lib/`)**

- `workerd.capnp`: танзими мустақили маҳаллии `workerd`
- `moon.mod`, `package.json`: рӯйхати модулҳои MoonBit ва вобастагиҳои Bun
- `build.js` / `lib/build.js`: компилкунии MoonBit, фасоркунии `moon-wasm-opt` ва ҳисобкунии ҳаҷми Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: санҷиши imports-и статикӣ ва санҷиши интеграсионии `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: оғози `workerd`-и маҳаллӣ ва хизмати TCP echo
- `dist.js` / `lib/cloudflare.js`: баровардани Worker тавассути API-и Cloudflare ва санҷиши онлайн

### Нусхаҳои занҷираи корӣ

| Асбоб | Нусха |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Чор: Қадам ба қадам оғоз

### Қадами 1: Аввал иҷро кунед

Баъд аз насби вобастагиҳо `./test.js`-ро иҷро кунед ва таъмин шавед, ки дар компутери маҳаллӣ MoonBit, Bun ва `workerd` бо ҳам бе мушкил кор мекунанд:

```sh
bun install
./test.js
```

Агар санҷиш гузарад, баромад чунин аст:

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

Агар лозим бошад, маршрутҳо-ро дастӣ дархост кунед, `./dev.js`-ро иҷро кунед ва хизмати маҳаллӣ-ро оғоз кунед. Ин скрипт ҳамзамон `127.0.0.1:8787` (HTTP) ва `127.0.0.1:19999` (TCP echo)-ро гӯш мекунад:

```sh
./dev.js
```

Баъд метавонед бо `curl` интерфейс-ро санҷед:

```sh
# Вазъи дастгирии runtime, функсияҳои содиршуда ва JSPI
curl http://127.0.0.1:8787/

# Параметри чиниро ворид кунед ва матни саломатиро баргиронед
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Таҳлили матне, ки ASCII, чинӣ ва Emoji-ро омехта дорад
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Рафт-баргашти матни бисёрсорхатии POST
curl -X POST --data-binary 'line1
Салом 👋' http://127.0.0.1:8787/echo

# Дархости асинхронии интерфейси болотарин бо таъхир тавассути JSPI
curl 'http://127.0.0.1:8787/fetch'

# Дархости хизмати TCP echo-и порти 19999-и маҳаллӣ тавассути JSPI ва connect()
curl 'http://127.0.0.1:8787/tcp'

# Фиристодани дархости холиси HTTP/1.0 ба example.com:80 тавассути TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Коди repository низ ба <https://mooncf-app.5kk.workers.dev/> ҷорӣ шудааст; `http://127.0.0.1:8787`-ро дар фармонҳои болои зикршуда бо суроғаи онлайн иваз кунед, то мустақиман дастрасӣ пайдо кунед (маҳдудияти TCP-и онлайн-ро дар қадами 4 бинед).

### Қадами 2: Копияи сифрии матн (JS String Builtins)

Вақте JS String Builtins вуҷуд надошта бошад, барои мубодилаи матн байни JS ва Wasm бояд аз хотираи хаттӣ истифода бурда, табдили кодбандӣ ва нусхабардории анҷом дода шавад. Баъд аз фаъол кардани ин хусусият, `String`-и MoonBit ба таври мустақим ба ишораи матни аслӣи JS дар V8 мувофиқат мекунад ва дар интиқоли аргументҳо, баргашт ва пайваст кардани матн дигар копияи хотираи хаттӣ лозим нест.

Файли танзими бастаи решагии `src/moon.pkg` чунин аст:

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

`foreign_library` маънои онро дорад, ки бастаи решагӣ ба ҳайси модули китобхона барои истинод аз мизбон компил карда мешавад. Бастаҳои зерин `src/text/moon.pkg`, `src/fetch/moon.pkg` ва `src/tcp/moon.pkg` ҳамчун `pkgtype(kind: "library")` эълон шудаанд ва имкониятҳои ҳамон `wasm-gc`-ро барои пайваст кардан танзим доранд.

`src/app.mbt` барои содир кардани функсияи воридотӣ аз `#export_name(...)` истифода мебарад ва `src/text/text.mbt` мустақиман аз усулҳои стандартии матн истифода мебарад:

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

Вақте `"Hello 世界 👋"`-ро ворид кунед, `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`-ро бармегардонад. Emoji `👋` 2 воҳиди коди UTF-16-ро ишғол мекунад, бинобар ин `length()` `11` аст, `char_length()`, ки аз рӯи кодҳои Unicode ҳисоб мешавад, `10` аст ва `rev()` ҷуфтҳои суругат-ро намекозад.

Дар тарафи мизбон бояд аломати мутобиқшавиро дар `workerd.capnp` фаъол кард:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Агар ин аломат набуд, `workerd` `wasm:js-string`-ро ҳамчун import-и оддӣ ҷустуҷӯ мекунад ва ба нокоми инстантатсия оварда мерасонад.

Бо `lib/wasm.js` `_build/mooncf.wasm`-ро таҳлил кунед ва ҳамаи imports-и статикӣ-ро мебинед:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 доимии глобалии матн
```

Вақте дар runtime-и `workerd` `GET /`-ро дастрас кунед, `WebAssembly.Module.imports()` танҳо `env`-ро бармегардонад, зеро builtins ва доимиҳои матн аллакай аз ҷониби embedder мустақиман пешниҳод шудаанд.

### Қадами 3: `fetch`-и асинхронӣ (JSPI)

`moonbitlang/core/async` ҳозир чархаи ҳодисаҳо барои `wasm-gc` надорад ва даъвати мустақими `@async.sleep` хатогии `sleep() is unimplemented on WASM backend`-ро нишон медиҳад. Ин лоиҳа барои пайваст кардани I/O-и асинхронӣ аз JSPI истифода мебарад: тарафи MoonBit навишти функсияҳои синхронӣ-ро нигоҳ медорад ва ҳангоми интизор шудан V8 stack-и даъвои Wasm-ро мунтазӣ ва барқарор мекунад.

Аввал дар `src/fetch/fetch.mbt` мувофиқи имзои синхронӣ функсияи воридкунии мизбон `env.fetch`-ро эълон кунед:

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

Сипас дар ду тарафи `src/worker/wasm.js` муҳосабаи JSPI-ро омода кунед: воридкунии асинхрониро бо `WebAssembly.Suspending` муҳосаба кунед, нуқтаи оғози асинхрониро бо `WebAssembly.promising` ҳамчун функсияи баргардонандаи `Promise` содир кунед:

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

Барои санҷидани раванди муаллақ кардан ва барқароршавӣ, `src/worker/upstream.js` бо истифода аз `await scheduler.wait(ms)` таъхири воқеии асинхронӣ эҷод мекунад:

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

Ҳангоми дархости `/fetch?path=/delay?ms=300&text=...`, V8 тавассути `fetchSummary` ба Wasm ворид шуда, `host_fetch`-ро даъват мекунад, ки воридкунии `Suspending`-ро мезанад ва фрейми ҷории стекро муаллақ месозад; пас аз баргаштани ҷавоби `upstream.js`, V8 фрейми стекро барқарор карда, иҷрои `summarize`-ро идома дода, ниҳоят `Promise`-ро иҷро мекунад.

### Қадами 4: TCP-и аслӣ (`cloudflare:sockets`)

TCP-и баромада ҳамон механизми JSPI-ро такроран истифода мебарад. `src/tcp/tcp.mbt` воридкунии `host_tcp`-ро эълон карда, 64 ҳарфи аввалро гирифта хулоса бармегардонад:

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

`src/worker/tcp.js` функсияи `connect()`-и Cloudflare Workers-ро барои тавлиди пайвастагӣ ва хондану навиштани додаҳои ҷараён даъват мекунад, ҳадди аксари хондани якдафъаина `MAX_BYTES = 65536` аст ва дар охир дар `finally` сокет баста мешавад:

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

`src/worker/wasm.js` атрофи `tcpExchange` блоки `try/catch` гузоштааст; ҳангоми ба вуҷуд омадани хатои пайвастагӣ ба MoonBit `"TCP_ERROR: <маълумоти хато>"` бармегардонад.

Барои иҷрои маҳаллӣ бояд ба `workerd` дастрасӣ ба localhost ва шабака дода шавад. Дар `workerd.capnp` хидмати `internet` муайян шудааст:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

`lib/tcp-server.js`-и ҳамроҳ ба `127.0.0.1:19999` гӯш медиҳад, пас аз гирифтани додаҳо `"echo:" + payload`-ро нависфта бармегардонад ва пайвастагиро мебандад. Дар `workerd`-и мустақили маҳаллӣ ҳамаи санҷишҳои `/tcp` гузаштанд; ҳисоби ҳозираи санҷишӣ ҳангоми иҷрои `connect()` дар сервери онлайнии Cloudflare `TCP_ERROR: proxy request failed` бармегардонад, бинобар ин `./dist.js` аз рӯи фарз санҷиши TCP-и онлайниро сарфи назар мекунад ва бо `CF_TEST_TCP=1 ./dist.js` маҷбурона иҷро кардан мумкин аст.

### Қадами 5: Оптимизатсияи ҳаҷм (`moon-wasm-opt`)

`lib/build.js` пас аз компилатсияи `release` абзори `moon-wasm-opt` (Binaryen 125)-и дохилии занҷираи асбобҳои MoonBit-ро барои оптимизатсияи дуюмдафъа мепазд:

| Марҳила | Ҳаҷм |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (коҳиш 2.2 KB, 35.9% кам шуд) |
| Баъди фишурдани Brotli | `1.8 KB` |

Фармонҳои истифодашуда чунинанд:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Таъсири параметрҳо ба се гурӯҳ тақсим мешавад:

- `--enable-gc --enable-reference-types --enable-multivalue`: дастгирии WasmGC, навъҳои истинодӣ ва чанд қимати баргардонандаро фаъол мекунад.
- `-O4 --converge`: оптимизатсияи сатҳи баландтаринро анҷом дода, то вақте такрор мекунад, ки ҳаҷм дигар тағйир наёбад.
- `--strip-debug --strip-producers --strip-target-features`: иттилооти танзими (debug) ва сегментҳои метадатаи ғайри вақти иҷроиро хориҷ мекунад.

Ду навъи pass-ро фаъол кардан мумкин нест: `--gto` / `--remove-unused-types` / `--type-merging` ба фарзияи `--closed-world` ниёз доранд ва модули китобхонае, ки `imports`-и мизбон дорад, вайрон мекунанд; `--minify-imports` номҳои воридшавиро дигаргузорӣ карда, созишномаҳои модулӣ ва пайвастшавиҳои дохилии `workerd`-ро вайрон мекунад.

### Қадами 6: Роҳгузаронӣ, санҷиш ва нашр

#### Роҳгузаронии HTTP

| Усул | Роҳ | Шарҳ |
| --- | --- | --- |
| `GET` | `/` | Иттилоот дар бораи вақти иҷро, экспортҳои wasm ва дастгирии JSPI |
| `GET` | `/hello?name=World` | Сатрро ба MoonBit меррасонад, саломро мепайвандад ва бармегардонад |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Дарозии UTF-16, шумораи кодҳо, ҳарфи аввал, 3 ҳарфи аввал ва натиҷаи баръакс |
| `POST` | `/echo` | Сатри бадани дархостро бе тағйир бармегардонад (барои усулҳои ғайри POST `405` бармегардонад) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit тавассути JSPI ба `UPSTREAM.fetch`-и болоӣ муроҷиат мекунад |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit тавассути JSPI ба `cloudflare:sockets` муроҷиат мекунад |
| Дигар | Роҳҳои дигар | `404` бо `{ error: "not_found" }` бармегардонад |

#### Санҷиши автоматӣ ва нашр

`./test.js` пайдарпай се марҳилаи санҷишро анҷом медиҳад: сохтмонро иҷро карда, коҳиши ҳаҷмро тасдиқ мекунад; ба таври статикӣ 5 экспорти `wasm:js-string` ва константаҳои `wasm:js/string-constants`-ро месанҷад; `workerd` ва хидмати маҳаллии TCP echo-ро роҳандозӣ карда, ҳамаи ҳолатҳои санҷиши HTTP/JSPI/TCP дар `lib/cases.js`-ро иҷро мекунад.

Ҷойгиркунии онлайнро `./dist.js` ва `lib/cloudflare.js` тавассути муроҷиати мустақим ба Cloudflare Workers REST API v4 анҷом медиҳанд ва насби `wrangler` зарур нест. Пеш аз ҷойгиркунӣ `CF_ID` ва `CF_TOKEN`-ро дар `~/.config/token/cf.js` (ё тавассути `CF_CONFIG` роҳи дигарро муайян карда) содир кунед:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token-и дорои иҷозаи таҳрир дар Workers";
```

Пас аз иҷрои `./dist.js`, скрипт дубора `.wasm`-ро компилатсия ва оптимизатсия мекунад, `mooncf-upstream` ва `mooncf-app`-ро бор мекунад ва онҳоро ба `UPSTREAM` пайваст месозад, доменҳои зерии `workers.dev`-и ҳардуяшонро фаъол мекунад ва сипас барои суроғаҳои онлайнӣ санҷиши `onlineCases`-ро иҷро менамояд.

#### Фармонҳои маъмул

| Фармон | Тавсиф |
| --- | --- |
| `bun install` | Насб кардани вобастагиҳо (аз ҷумла `workerd`) |
| `./build.js` | Сохтан, оптимизатсия кардан ва баровардани андозаи `.wasm` ва Brotli |
| `./test.js` | Иҷрои санҷишҳои сохтмонӣ, импорти статикӣ ва санҷишҳои интегралии маҳаллӣ |
| `./dev.js` | Оғози `workerd`-и маҳаллӣ (`127.0.0.1:8787`) ва хидмати TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Нашр ба Cloudflare ва иҷрои санҷиши онлайнӣ |
| `CF_TEST_TCP=1 ./dist.js` | Нашр кардан ва иҷрои маҷбурии санҷиши TCP-и онлайнӣ |

## Панҷ. Нақшаҳои минбаъда

Дар лоиҳаи кунунӣ тарзи ҳамкории `wasm-gc`, JS String Builtins, JSPI ва `cloudflare:sockets` аллакай санҷида шудааст. Дар минбаъда нақша дорем, ки дар асоси ин имкониятҳоро ба китобхонаҳои мустақили муштарии PostgreSQL ва Redis густариш диҳем:

1. **Қабати интиқоли ҷараёни байтӣ (`mooncf/socket`)**: Дархости ягонаи матнии кунуниро ба пули хондану навиштани ҷараёни байтии пайвастагии дарозмуддат (`Bytes` / `Uint8Array`) табдил додан, дастгирии `secureTransport: "off" | "on" | "starttls"`, навсозии `socket.startTls()` ва коркарди тайм-аут.
2. **Муштарии Redis (`mooncf/redis`)**: Бо истифода аз MoonBit-и холис иҷро кардани таҳлил ва рамзгузории ҷараёнии RESP2 / RESP3, дастгирии `AUTH` / `HELLO`, фармонҳои маъмулии KV/Hash/List/ZSet, Pipeline ва `MULTI` / `EXEC`.
3. **Муштарии PostgreSQL (`mooncf/pg`)**: Бо истифода аз MoonBit-и холис амалӣ кардани Wire Protocol v3, аз ҷумла `SSLRequest`, `StartupMessage`, тасдиқи Cleartext / MD5 / SCRAM-SHA-256, дархостҳои параметришудаи Simple/Extended Query, муомилаҳо ва декод кардани навъҳои маъмул.

## Шаш. Маводи истинодӣ

- [Блоги расмии MoonBit: Тавсифи дастгирии JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Дастури расмии MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Анбори пешниҳоди WebAssembly GC](https://github.com/WebAssembly/gc)
- [Пешниҳоди WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Пешниҳоди WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Блоги расмии V8: Муаррифии WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Анбори манбаи кушодаи Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Дастури Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Дастури Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Суроғаи намоиши онлайнӣи mooncf](https://mooncf-app.5kk.workers.dev/)
