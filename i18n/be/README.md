# mooncf

Мінімальны практычны праект на MoonBit `wasm-gc` і незалежным `workerd`. На дадзены момант функцыянуюць HTTP-маршрутызацыя, строкі без капіравання праз JS String Builtins, асінхронны `fetch` і TCP-злучэнні праз `cloudflare:sockets` з выкарыстаннем JSPI. Пасля аптымізацыі аб'ём `.wasm` складае 4,0 KB (1,8 KB пасля сціскання Brotli).

На аснове гэтага падмурка наступным крокам праекта з'яўляецца стварэнне на рэальным узроўні бібліятэк злучэнняў для PostgreSQL (Wire Protocol v3) і Redis (RESP2 / RESP3), прадстаўленых для выкарыстання ў MoonBit `wasm-gc` на аснове Cloudflare `connect()`.

## 1. Перадгісторыя

Cloudflare Workers і яго адкрытае асяроддзе выканання `workerd` працуюць на V8 Isolates і маюць строгае абмежаванне на памер пакета скрыптаў і час халоднага старту. У такім асяроддзі ўвядзенне моў, іншых за JavaScript, раней асноўна ўтрымлівалася трыма праблемамі:

- **Памер асяроддзя выканання**: Мовы з калекшнам смецця (напрыклад, Go) звычайна патрабуюць уключэння асяроддзя выканання і GC у `.wasm`, пры чым аб'ём часта дасягае некалькіх МБ; Rust мае меншы памер, але ў бізнес-лагіцы неабходна ўлічваць уласнасць і клейкі код `wasm-bindgen`.
- **Выдаткі на кадаванне і дэкадаванне строкаў**: У традыцыйным Wasm няма ўбудаванага тыпу строкаў, таму пры кожным перадачы строкі паміж JS і Wasm неабходна выконваць ператварэнне UTF-8 / UTF-16 і капіраванне ў лінейнай памяці.
- **Адаптацыя асінхроннага У/В**: Краёвая лагіка значна залежыць ад `fetch` і сеткавых злучэнняў; традыцыйны сінхронны Wasm не можа непасрэдна чакаць JS `Promise`, а пераход на Asyncify-інструменты павялічвае памер выніковага прадукту.

MoonBit і тры функцыянальныя магчымасці WebAssembly адначасова вырашаюць усе тры тыпы праблем:

- **WasmGC**: Раскладка аб'ектаў і калекшанне смецця непасрэдна перадаюцца гаспадарчому рухунку V8, без неабходнасці ўпакоўкі асяроддзя выканання ў `.wasm`.
- **JS String Builtins**: Праз `wasm:js-string` і `wasm:js/string-constants` даецца магчымасць, каб MoonBit `String` непасрэдна адпавядаў аб'ектам JS-строкаў у V8, рэалізуючы перадачу і вяртанне параметраў без капіравання.
- **JSPI (JavaScript Promise Integration)**: Праз `WebAssembly.Suspending` і `WebAssembly.promising` рухунка V8 прыпыняе і аднаўляе стос выклікаў Wasm, што дазваляе MoonBit выклікаць асінхронныя API гаспадара звычайным сінхронным спосабам.

Раннія версіі `workerd` пры загрузцы статычных `.wasm`-модуляў не перадавалі патрэбныя параметры кампаляцыі для JS String Builtins, у выніку інстынцыяванне модуляў з `wasm:js-string` правалівалася. Навінейшы `workerd` (версія, правераная ў гэтым тэксце: `workerd@1.20261216.1` / V8 `16.0.141.12`) дадаў флаг сумяшчальнасці `wasm_esm_integration_builtins` і аўтаматычна праяўляе JSPI, што дазваляе гэтай камбінацыі цалкам працаваць і лакальна, і ў вытворным асяроддзі.

## 2. Мэта

1. Даць шаблон мінімальнага праекту на MoonBit `wasm-gc` + `workerd`, які можна непасрэдна дэмантаваць і выкарыстоўваць паўторна.
2. Пацвердзіць супрацоўніцтва без капіравання праз `JS String Builtins` для ASCII, кітайскага пісменства і пар прагаты Emoji.
3. Пацвердзіць моставанне асінхроннага `fetch` і выхадных TCP-злучэнняў праз `cloudflare:sockets` з выкарыстаннем JSPI.
4. Падаць параметры сціскання памеру для `moon-wasm-opt`, сродкі лакальнага аўтаматызаванага тэставання і сярэднікі публікацыі праз Cloudflare API, каб заклацшы аснову для наступнага ўпакоўвання бібліятэк злучэнняў PostgreSQL / Redis.

## 3. Структура і інструментальны ланцужок

### Схемы выклікаў

```mermaid
flowchart TD
    Client["HTTP Client (curl / браўзер)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-маршрутызацыя"]
        WasmJS["src/worker/wasm.js — JSPI-абгортка (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"выклік экспартаваных функцый"| WasmJS
        WasmJS <-->|"String без капіравання (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI прыпыненне/аднаўленне)"| Upstream
        Wasm -.->|"env.tcp (JSPI прыпыненне/аднаўленне)"| TcpJS
    end

    TcpJS -->|"connect() выхадныя TCP"| TcpSrv["TCP-сэрвіс (127.0.0.1:19999 / публічная сетка)"]
```

`index.js` адказвае за прыём запытаў і маршрутызацыю, `wasm.js` — за інстынцыяванне `.wasm` і моставанне асінхронных магчымасцей праз JSPI; апрацоўка строкаў і фарміраванне вынікаў адбываецца ў `_build/mooncf.wasm`.

### Выпіска дырэкторый

**Крынічны код MoonBit (`src/`)**

- `src/moon.pkg`: канфігурацыя караннага пакета, дэкляруе тып `foreign_library` і параметры звязвання `wasm-gc`
- `src/app.mbt`: экспартуе `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` і `moon.pkg`, склейванне строкаў і аналіз Unicode
- `src/fetch/`: `fetch.mbt` і `moon.pkg`, імпорт `env.fetch` і вяртанне рэзюме адказу
- `src/tcp/`: `tcp.mbt` і `moon.pkg`, імпарт `env.tcp` і вяртанне зводкі адказу TCP

**Узровень хасця Worker (`src/worker/`)**

- `src/worker/index.js`: кропка ўваходу `workerd` і маршрутызацыя HTTP
- `src/worker/wasm.js`: інстанцыяванне wasm і абгортка `fetch` / `tcp` з дапамогай JSPI
- `src/worker/tcp.js`: рэалізацыя чытання-запісу `connect()` праз `cloudflare:sockets`
- `src/worker/upstream.js`: верхні Worker з затрымкай `scheduler.wait()`

**Канфігурацыя і скрыпты (карэнны каталог і `lib/`)**

- `workerd.capnp`: лакальная асобная канфігурацыя `workerd`
- `moon.mod`, `package.json`: спіс модуляў MoonBit і залежнасцяў Bun
- `build.js` / `lib/build.js`: кампаіляцыя MoonBit, сцісненне `moon-wasm-opt` і статыстыка аб'ёму Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: праверка статычных imports і інтэграцыйныя тэсты `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: запуск лакальнага `workerd` і TCP echo-сервісу
- `dist.js` / `lib/cloudflare.js`: загрузка Worker праз Cloudflare API і праверка ў вытворчасці

### Версіі інструментаў

| Інструмент | Версія |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Покрокава ў дзеянні

### Крок 1: Спачатку запускаем

Пасля ўстаноўкі залежнасцяў выканаць `./test.js`, каб пераканацца, што MoonBit, Bun і `workerd` на гэтым камп'ютары працуюць у адзінстве:

```sh
bun install
./test.js
```

Пасля паспяховага прайсці тэстаў выхадны вынік:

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

Каб уручную запытаць асобныя рэсурсы, выканаць `./dev.js` для лагачага лагачага лакальнага сервісу. Гэты скрыпт адначасова слухае `127.0.0.1:8787` (HTTP) і `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Затым можна праверыць інтэрфэйс праз `curl`:

```sh
# Стан падтрымкі рантайму, экспартаваных функцый і JSPI
curl http://127.0.0.1:8787/

# Падаванне кітайскага параметра, вяртанне віншавальнага радка
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Аналіз радка з сумессю ASCII, кітайскага і Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST шматрадкавага тэксту ў абодва бакі
curl -X POST --data-binary 'line1
Прывітанне 👋' http://127.0.0.1:8787/echo

# Асіхронны запыт да верхняга інтэрфейсу з затрымкай праз JSPI
curl 'http://127.0.0.1:8787/fetch'

# Запыт лакальнага TCP echo-сервісу на порце 19999 праз JSPI і connect()
curl 'http://127.0.0.1:8787/tcp'

# Адсылка сырага HTTP/1.0 запыту на example.com:80 праз TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Код рэпазіторыю таксама размешчаны на <https://mooncf-app.5kk.workers.dev/>, замяніўшы ў прыведзеных камандах `http://127.0.0.1:8787` на вытворчы адрас, можна непасрэдна атрымаць доступ (абмежаванні вытворчага TCP глядзіце ў кроку 4).

### Крок 2: Нулявое капіраванне радкоў (JS String Builtins)

Без JS String Builtins абмен радкамі паміж JS і Wasm патрабуе пераўтварэння кадоўкі і капіравання праз лінейную памяць. Пасля ўключэння гэтай функцыі `String` у MoonBit адпавядае натуральным JS-радкоў V8 непасрэдна, і перадача параметраў функцыям, вяртанне значэнняў і склейванне радкоў больш не патрабуюць капіравання лінейнай памяці.

Канфігурацыйны файл коранвога пачатка `src/moon.pkg` наступны:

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

`foreign_library` азначае, што корановае пачатак кампілюецца ў бібліятэчны модуль для выклікаў з боку хост-прымянення. Падпачаткі `src/text/moon.pkg`, `src/fetch/moon.pkg` і `src/tcp/moon.pkg` абвешчаны як `pkgtype(kind: "library")` з тымі ж параметрамі звязвання `wasm-gc`.

`src/app.mbt` выкарыстоўвае `#export_name(...)` для экспарту функцый уходу, `src/text/text.mbt` непасрэдна выкарыстоўвае стандартныя метады радкоў:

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

Пры падачым `"Hello 世界 👋"` `/analyze` вяртае `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` займае 2 кодавыя адзінкі UTF-16, таму `length()` роўны `11`, а `char_length()` па ліку кодавых пазнак Unicode роўны `10`, і `rev()` таксама не разрывае прадстаўніцкія пары.

На баку хосту трэба ўключыць сумяшчальны флаг у `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Калі гэты флаг адсутнічае, `workerd` будзе шукаць `wasm:js-string` як звычайны import, што прывядзе да памылкі інстанцыявання.

Разбора `_build/mooncf.wasm` праз `lib/wasm.js` паказвае ўсе статычныя imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 глабальных зменных-радкоў-канстант
```

А ў рантайме `workerd` пры доступе `GET /`, `WebAssembly.Module.imports()` вяртае толькі `env`, таму што builtins і радкавыя канстанты прадстаўляюцца embedder непасрэдна.

### Крок 3: Асіхронны `fetch` (JSPI)

`moonbitlang/core/async` пакуль не мае рэалізацыі цыкла падзей для `wasm-gc`, непасрэднае выкліканне `@async.sleep` выклічае памылку `sleep() is unimplemented on WASM backend`. Гэты праект выкарыстоўвае JSPI для асіхроннага уводу-вываду: на баку MoonBit захоўваецца сіхронны запіс функцый, а падчас чакання V8 прыпынляе і аднаўляе выклікачны стек Wasm.

Спачатку ў `src/fetch/fetch.mbt` па сінхронным подпісе абвяшыце імпортную функцыю гаспадара `env.fetch`:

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

Затым у `src/worker/wasm.js` з абодвух бакоў выканайце JSPI-абгортку: асіночны імпорт ахапіце `WebAssembly.Suspending`, асіночны ўваход экспартуйце праз `WebAssembly.promising` у выглядзе функцыі, якая вяртае `Promise`:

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

Каб праверыць працэс прыпынення і аднаўлення, `src/worker/upstream.js` выкарыстоўвае `await scheduler.wait(ms)` для стварэння сапраўднай асіночнай затрымкі:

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

Пры запыце `/fetch?path=/delay?ms=300&text=...` V8 праз `fetchSummary` трапляе ў Wasm, выклік `host_fetch` сутыкаецца з імпортам `Suspending` і прыпыняе бягучую рамку сцела; калі адказ `upstream.js` вяртаецца, V8 аднаўляе рамку сцела і працягвае выкананне `summarize`, у выніку здзейсніўшы `Promise`.

### Крок 4: натыўны TCP (`cloudflare:sockets`)

Выхадны TCP выкарыстоўвае тую жую JSPI-механіку. `src/tcp/tcp.mbt` абвяшчае імпорт `host_tcp` і вяртае вытрымку з першых 64 сімвалаў:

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

`src/worker/tcp.js` выклікае `connect()` Cloudflare Workers для стварэння злучэння і чытання/запісу патoka даных, ліміт аднаго чытання `MAX_BYTES = 65536`, у канцы ў `finally` закрывае сакэт:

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

`src/worker/wasm.js` дадаў `try/catch` вакол `tcpExchange`, пры надзвычайнай сітуацыі злучэння вяртае ў MoonBit `"TCP_ERROR: <інфармацыя пра памылку>"`.

Для лакальнага запуску трэба дазволіць `workerd` доступ да лакальнага паваротнага інтэрфейсу і сеткі. У `workerd.capnp` канфігуравана служба `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Суправаджальны `lib/tcp-server.js` слухае `127.0.0.1:19999`, атрымаўшы даныя, піша назад `"echo:" + payload` і закрывае злучэнне. У лакальным незалежным `workerd` усе тэсты `/tcp` прайшлі паспяхова; бягучы тэстававаны рахунак у Cloudflare ў прадукцыйным асяроддзі пры выкананні `connect()` вяртае `TCP_ERROR: proxy request failed`, таму `./dist.js` па змаўчанні прапускае прадукцыйную праверку TCP, можа быць вымушана праз `CF_TEST_TCP=1 ./dist.js`.

### Крок 5: аптымізацыя памеру (`moon-wasm-opt`)

`lib/build.js` пасля кампіляцыі `release` выклікае `moon-wasm-opt` (Binaryen 125), які ідзе ў камплекце інструментаў MoonBit, для паўторнай аптымізацыі:

| Этап | Памер |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (зніжэнне на 2.2 KB, на 35.9% менш) |
| Пасля стыснення Brotli | `1.8 KB` |

Выкарыстоўваемая каманда:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Дзеянне параметраў падзяляецца на тры групы:

- `--enable-gc --enable-reference-types --enable-multivalue`: уключэнне падтрымкі WasmGC, тыпаў-спасылак і некалькіх значэнняў вяртання.
- `-O4 --converge`: аптымізацыя найвышэйшага ўзроўню з ітэраваннем пакуль памер не перастае змяняцца.
- `--strip-debug --strip-producers --strip-target-features`: выдаленне інфармацыі для адпрацоўкі і метаданых, не звязаных з часам выканання.

Дзве катэгорыі pass не магучы быць уключаныя: `--gto` / `--remove-unused-types` / `--type-merging` патрабуюць здагаду `--closed-world` і пашкодзяць бібліятэчныя модулі з імпортамі гаспадара; `--minify-imports` перапішае імёны імпортаў і пашкодзіць пагадненні аб модулях і ўбудаваных спражэннях `workerd`.

### Крок 6: маршрутызацыя, тэсціраванне і публікацыя

#### HTTP-маршруты

| Мэтад | Шлях | Тлумачэнне |
| --- | --- | --- |
| `GET` | `/` | Інфармацыя пра асяроддзе выканання, wasm exports і падтрымку JSPI |
| `GET` | `/hello?name=World` | Растр перадаецца ў MoonBit, фармуецца вітальны тэкст і вяртаецца |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Даўжыня ў UTF-16, колькасць сімвалаў, першы сімвал, першыя 3 сімвалы, вынік адваротнага парадку |
| `POST` | `/echo` | Растр цела запыту вяртаецца як ёсць (запыты не POST вяртаюць `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit праз JSPI выклікае верхнюю `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit праз JSPI выклікае `cloudflare:sockets` |
| Іншае | Іншыя шляхі | Вяртае `404` `{ error: "not_found" }` |

#### Аўтаматызаванае тэсціраванне і публікацыя

`./test.js` паслядоўна выконвае тры крокі пацвярджэння: збудаванне і праверка зніжэння памеру, статычная праверка 5 экспортаў `wasm:js-string` і канстант `wasm:js/string-constants`, запуск `workerd` і лакальнай TCP echo-службы для выканання ўсіх выпадкаў HTTP/JSPI/TCP з `lib/cases.js`.

Прадукцыйнае разгортванне рэалізуецца праз `./dist.js` і `lib/cloudflare.js`, якія непасрэдна выклікаюць Cloudflare Workers REST API v4, без неабходнасці ўсталявання `wrangler`. Перад разгортваннем экспартуйце `CF_ID` і `CF_TOKEN` у `~/.config/token/cf.js` (або зададзіце шлях праз `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-токен з правамі рэдагавання Workers";
```

Пасля выканання `./dist.js` скрипт перакампылюе і аптымізуе `.wasm`, загружае `mooncf-upstream` і `mooncf-app`, прывязвае `UPSTREAM`, уключае паддамены `workers.dev` для абодвух, а затым выконвае праверку `onlineCases` для прадукцыйнага адрасу.

#### Часта выкарыстоўваемыя каманды

| Каманда | Абазначэнне |
| --- | --- |
| `bun install` | Усталёўка залежнасцяў (у тым ліку `workerd`) |
| `./build.js` | Пабудова, аптымізацыя і вывод `.wasm` і памера ў фармаце Brotli |
| `./test.js` | Запуск пабудовы, статычных imports і лакальных інтэграцыйных тэстаў |
| `./dev.js` | Запуск лакальнага `workerd` (`127.0.0.1:8787`) і TCP echo-службы (`127.0.0.1:19999`) |
| `./dist.js` | Публікацыя ў Cloudflare і правядзенне прадукцыйнай праверкі |
| `CF_TEST_TCP=1 ./dist.js` | Публікацыя і прымусовы запуск прадукцыйнай TCP-праверкі |

## 5. Планы на наступны этап

Бягучы праект ужо пацвердзіў спосабы ўзаемадзеяння `wasm-gc`, JS String Builtins, JSPI і `cloudflare:sockets`; далей плануецца пашырыць гэта ў асобныя бібліятэкі кліентаў PostgreSQL і Redis:

1. **Штучны слой перадачы байтавага патоку (`mooncf/socket`)**: пераўтварэнне бягучага аднаразовага тэкставога запыту ў мост для чытання і запісу дынамічнага байтавага патоку пастаяннага злучэння (`Bytes` / `Uint8Array`), падтрымка `secureTransport: "off" | "on" | "starttls"`, паляпшэнне `socket.startTls()` і апрацоўка праходу часу.
2. **Кліент Redis (`mooncf/redis`)**: рэалізацыя на чыстым MoonBit патоковага разбору і кадзіроўкі RESP2 / RESP3, падтрымка `AUTH` / `HELLO`, звычайных каманд KV/Hash/List/ZSet, Pipeline і `MULTI` / `EXEC`.
3. **Кліент PostgreSQL (`mooncf/pg`)**: рэалізацыя на чыстым MoonBit Wire Protocol v3, у тым ліку `SSLRequest`, `StartupMessage`, аўтарызацыя Cleartext / MD5 / SCRAM-SHA-256, параметрызаваныя запыты Simple/Extended Query, транзакцыі і дэкадзіроўка звычайных тыпаў.

## 6. Крыніцы

- [Афіцыйны блог MoonBit: тлумачэнне падтрымкі JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Афіцыйная дакументацыя MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Рэпазіторый прапановы WebAssembly GC](https://github.com/WebAssembly/gc)
- [Прапанова WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Прапанова WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Афіцыйны блог V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Рэпазіторый Cloudflare workerd (адкрыты код)](https://github.com/cloudflare/workerd)
- [Дакументацыя Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Дакументацыя Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Анлайн-дэманстрацыя mooncf](https://mooncf-app.5kk.workers.dev/)
