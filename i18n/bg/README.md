# mooncf

Минимален практически проект с MoonBit `wasm-gc` и самостоятелен `workerd`. В момента са реализирани HTTP маршрутизиране, JS String Builtins с нулево копиране на низове, асинхронен JSPI `fetch` и TCP свързване чрез `cloudflare:sockets`. Оптимизираният размер на `.wasm` е 4.0 KB (1.8 KB след Brotli компресия).

Върху тази основа следващата стъпка на проекта е да се опаковат нативни библиотеки за свързване с PostgreSQL (Wire Protocol v3) и Redis (RESP2 / RESP3), базирани на Cloudflare `connect()`, за употреба от MoonBit `wasm-gc`.

## I. Контекст

Cloudflare Workers и неговото отворено рантайм `workerd` работят върху V8 Isolates и имат строго ограничения по размер на скрипт-пакетите и времето за хладен старт. Въвеждането на не-JavaScript езици в такава среда в миналото се е спирало основно на три неща:

- **Размер на рантайма**: Езици с колекция на боклука (напр. Go) обикновено включват рантайма и GC в `.wasm`, което води до размер от няколко MB; Rust е по-малък по размер, но бизнес логиката изисква работа с притежание и `wasm-bindgen` лепило.
- **Разход за кодиране/декодиране на низове**: Традиционният Wasm няма нативен тип за низове; всяко предаване на низове между JS и Wasm изисква UTF-8 / UTF-16 трансформация и копиране в линейната памет.
- **Адаптация на асинхронен I/O**: Логиката на ръба силно зависи от `fetch` и мрежови връзки, а традиционният синхронен Wasm не може директно да чака JS `Promise`; преминаването към Asyncify инструментиране пък увеличава размера на генерираното.

MoonBit и три WebAssembly характеристики едновременно решават и трите категории проблеми:

- **WasmGC**: Разположението на обектите и колекцията на боклука се делегират директно на гостния V8 двигател, без да е необходимо включване на рантайм в `.wasm`.
- **JS String Builtins**: Чрез `wasm:js-string` и `wasm:js/string-constants` MoonBit `String` съответства директно на JS обект за низове в V8, постигайки нулево копиране при предаване и връщане на аргументи.
- **JSPI (JavaScript Promise Integration)**: Чрез `WebAssembly.Suspending` и `WebAssembly.promising`, V8 суспендира и възстановява Wasm стека на извиквания, което позволява на MoonBit да използва обикновено синхронно писане за извикване на асинхронни API на госта.

Ранните версии на `workerd` не са предавали необходимите опции за компилиране за JS String Builtins при зареждане на статични `.wasm` модули, което води до неуспешна инстанциализация на модули с `wasm:js-string`. Новите версии на `workerd` (версията, тествана в тази статия: `workerd@1.20261216.1` / V8 `16.0.141.12`) добавиха съвместимостния флаг `wasm_esm_integration_builtins` и осигуриха JSPI по подразбиране, което позволява тази комбинация да работи пълноценно както локално, така и онлайн.

## II. Цели

1. Да се осигури директно декомпозируем и за повторно използване минимален шаблон на проект с MoonBit `wasm-gc` + `workerd`.
2. Да се потвърди нулево копиране при обмена чрез `JS String Builtins` за ASCII, китайски текст и Emoji сурогатни двойки.
3. Да се потвърди мостът чрез JSPI за асинхронен `fetch` и изходящи TCP връзки с `cloudflare:sockets`.
4. Да се предоставят параметри за намаляване на размера чрез `moon-wasm-opt`, локални автоматизирани тестове и скрипт за публикуване през Cloudflare API, за да се постави основа за по-нататъшна опаковка на библиотеки за свързване с PostgreSQL / Redis.

## III. Структура и инструментална верига

### Взаимодействие на извикванията

```mermaid
flowchart TD
    Client["HTTP Client (curl / браузър)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP маршрутизиране"]
        WasmJS["src/worker/wasm.js — JSPI опаковка (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"извикване на експортирани функции"| WasmJS
        WasmJS <-->|"String с нулево копиране (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI суспендиране/възстановяване)"| Upstream
        Wasm -.->|"env.tcp (JSPI суспендиране/възстановяване)"| TcpJS
    end

    TcpJS -->|"connect() изходяща TCP"| TcpSrv["TCP сървър (127.0.0.1:19999 / публичен)"]
```

`index.js` отговаря за приемаване на заявки и разпределяне на маршрутите, `wasm.js` отговаря за инстанциализация на `.wasm` и мостове за асинхронни възможности чрез JSPI, докато обработка на низове и сглобяване на резултатите се извършват в `_build/mooncf.wasm`.

### Списък с директориите

**Изходен код на MoonBit (`src/`)**

- `src/moon.pkg`: Конфигурация на коренния пакет, декларираща тип `foreign_library` и опции за линкуване на `wasm-gc`
- `src/app.mbt`: Експортира `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` и `moon.pkg`, съединяване на низове и Unicode анализ
- `src/fetch/`: `fetch.mbt` и `moon.pkg`, импортира `env.fetch` и връща резюме на отговора
- `src/tcp/`: `tcp.mbt` и `moon.pkg`, импортира `env.tcp` и връща обобщение на TCP отговора

**Слой на Worker-домакин (`src/worker/`)**

- `src/worker/index.js`: входна точка за `workerd` и HTTP маршрути
- `src/worker/wasm.js`: инстанциране на wasm и опаковане на `fetch` / `tcp` с JSPI
- `src/worker/tcp.js`: реализация за четене/писане на `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: upstream Worker с закъснение от `scheduler.wait()`

**Конфигурация и скриптове (коренен директорий и `lib/`)**

- `workerd.capnp`: локална независимо `workerd` конфигурация
- `moon.mod`, `package.json`: MoonBit модул и списък с зависимости на Bun
- `build.js` / `lib/build.js`: компилиране на MoonBit, компресия с `moon-wasm-opt` и статистика за обема на Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: статична проверка на imports и интеграционни тестове за `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: стартиране на локален `workerd` и TCP echo услуга
- `dist.js` / `lib/cloudflare.js`: качване на Worker чрез Cloudflare API и онлайн валидация

### Версии на инструменталния комплект

| Инструмент | Версия |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Практика стъпка по стъпка

### Стъпка 1: Първо го пуснете да работи

След инсталирането на зависимостите изпълнете `./test.js`, за да потвърдите, че локалните MoonBit, Bun и `workerd` взаимодействат правилно:

```sh
bun install
./test.js
```

При успешен тест изходът е следният:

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

Ако искате ръчно да извикате различните маршрути, изпълнете `./dev.js` за стартиране на локалния сървър. Скриптът едновременно слуша `127.0.0.1:8787` (HTTP) и `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

После можете да потвърдите интерфейса с `curl`:

```sh
# Състояние на рантайма, експортирани функции и поддръжка на JSPI
curl http://127.0.0.1:8787/

# Предаване на параметър на китайски, връща поздравителен низ
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Анализ на низ, смесващ ASCII, китайски и Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST мултиредов текст напред-назад
curl -X POST --data-binary 'line1
Здравей 👋' http://127.0.0.1:8787/echo

# Асинхронен искане към upstream закъсняло API чрез JSPI
curl 'http://127.0.0.1:8787/fetch'

# Искане към локалния TCP echo сървър на порт 19999 чрез JSPI и connect()
curl 'http://127.0.0.1:8787/tcp'

# Изпращане на суров HTTP/1.0 запрос към example.com:80 чрез TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Кодът от репото също е разположен на <https://mooncf-app.5kk.workers.dev/>, заменете `http://127.0.0.1:8787` в горните команди с онлайн адреса и ще можете да го достъпите директно (ограниченията на онлайн TCP вижте стъпка 4).

### Стъпка 2: Нулево копиране на низове (JS String Builtins)

Без JS String Builtins обменът на низове между JS и Wasm изисква кодиране и копиране през линейната памет. След активиране на тази функция `String` в MoonBit директно съответства на нативен JS референс към низ в V8, и предаването на аргументи, връщането на стойности и конкатенацията на низове вече не копират линейна памет.

Конфигурационният файл на коренния пакет `src/moon.pkg` е следният:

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

`foreign_library` означава, че коренният пакет се компилира като библиотека за използване от домакина. Подпакетите `src/text/moon.pkg`, `src/fetch/moon.pkg` и `src/tcp/moon.pkg` са декларирани като `pkgtype(kind: "library")` и имат еднакви опции за линкуване на `wasm-gc`.

`src/app.mbt` използва `#export_name(...)` за експортиране на входната функция, `src/text/text.mbt` директно прилага стандартни методи за низове:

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

При предаване на `"Hello 世界 👋"`, `/analyze` връща `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Емоджито `👋` заема 2 кодови единици UTF-16, затова `length()` е `11`, `char_length()` (по юникод кодови точки) е `10`, а `rev()` не разпада сурожните двойки.

От страна на домакина е задължително да се включи флаг за съвместимост в `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ако флагът отсъства, `workerd` ще разглежда `wasm:js-string` като обикновен import за търсене, което води до неуспех на инстанцирането.

С разпознаване на `_build/mooncf.wasm` чрез `lib/wasm.js` може да се видят всички статични imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 глобални константи за низови данни
```

При runtime достъп до `GET /` в `workerd`, `WebAssembly.Module.imports()` връща само `env`, защото builtins-ите и низовите константи вече са предоставени директно от embedder-а.

### Стъпка 3: Асинхронен `fetch` (JSPI)

`moonbitlang/core/async` в момента няма реализация на събитийна циклична структура за `wasm-gc`; директното извикване на `@async.sleep` дава грешка `sleep() is unimplemented on WASM backend`. Този проект използва JSPI за асинхронен I/O: от страна на MoonBit се запазва синхронен стил на функции, а по време на изчакване V8 паузира и възстановява Wasm кодовата стопка.

Първо в `src/fetch/fetch.mbt` обяви синхронния подпис на функцията за импортиране на хоста `env.fetch`:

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

След това в `src/worker/wasm.js` обвий двете страни с JSPI: асинхронният импорт се обвива с `WebAssembly.Suspending`, а асинхронният входен пункт се експортира чрез `WebAssembly.promising` като функция, връщаща `Promise`:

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

За да провериш процеса на спиране и възстановяване, в `src/worker/upstream.js` използвай `await scheduler.wait(ms)`, за да създадеш реално асинхронно забавяне:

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

При заявка към `/fetch?path=/delay?ms=300&text=...`, V8 навлиза в Wasm чрез `fetchSummary`, извиква `host_fetch` и при съвпадение с импорта на `Suspending` спира текущия стек кадър; когато отговорът на `upstream.js` се върне, V8 възстановява стек кадъра, продължава изпълнението на `summarize` и накрая изпълнява `Promise`.

### Стъпка 4: Нативен TCP (`cloudflare:sockets`)

Изходящият TCP повторно използва същия механизъм JSPI. В `src/tcp/tcp.mbt` обяви импорта `host_tcp` и върни обобщение, като отсечеш първите 64 символа:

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

`src/worker/tcp.js` извиква `connect()` на Cloudflare Workers, за да установи връзка и да чете/пише потокови данни; максималният размер на едно четене е `MAX_BYTES = 65536`, а в края сокета се затваря в `finally`:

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

`src/worker/wasm.js` обгръща `tcpExchange` с `try/catch`; при изключение на връзката връща на MoonBit `"TCP_ERROR: <съобщение за грешка>"`.

За локално изпълнение трябва да позволиш на `workerd` достъп до локалния loopback и мрежата. Конфигурацията `workerd.capnp` задава услугата `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Съпътстващият `lib/tcp-server.js` слуша `127.0.0.1:19999`, при получаване на данни връща `"echo:" + payload` и затваря връзката. При локално независимо изпълнение на `workerd` всички тестове за `/tcp` минават успешно; текущият тестови акаунт обаче връща `TCP_ERROR: proxy request failed`, когато изпълнява `connect()` онлайн в Cloudflare. Затова `./dist.js` по подразбиране пропуска онлайн проверката на TCP и може да бъде принуден да я изпълни с `CF_TEST_TCP=1 ./dist.js`.

### Стъпка 5: Оптимизация на размера (`moon-wasm-opt`)

`lib/build.js` след компилацията в режим `release` извиква вградения в инструментариума на MoonBit `moon-wasm-opt` (Binaryen 125) за вторична оптимизация:

| Етап | Размер |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (намаляване с 2.2 KB, спад от 35.9%) |
| След компресия с Brotli | `1.8 KB` |

Използваните команди са:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Параметрите са разделени в три групи:

- `--enable-gc --enable-reference-types --enable-multivalue`: включват WasmGC, типове за препратки и поддръжка на множествени връщани стойности.
- `-O4 --converge`: оптимизация на най-високо ниво с итерации, докато размерът спре да се променя.
- `--strip-debug --strip-producers --strip-target-features`: премахват отладъчна информация и несащрани по време на изпълнение метаданни.

Има две категории пасове, които не могат да се включат: `--gto` / `--remove-unused-types` / `--type-merging` изискват предположението `--closed-world` и биха повредили библиотечните модули с хост `imports`; `--minify-imports` променя имената на импортите и нарушава договорките на `workerd` за модули и вградени връзки.

### Стъпка 6: Маршрутизация, тестове и публикуване

#### HTTP маршрутизация

| Метод | Път | Описание |
| --- | --- | --- |
| `GET` | `/` | Информация за средата за изпълнение, експортите на Wasm и поддръжката на JSPI |
| `GET` | `/hello?name=World` | Предава низ на MoonBit, който го обединява с поздравление и го връща |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Дължина в UTF-16, брой кодови точки, първи символ, първите 3 символа и обърнат резултат |
| `POST` | `/echo` | Връща низа от тялото на заявката обратно (за други методи връща `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit извиква `UPSTREAM.fetch` през JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit извиква `cloudflare:sockets` през JSPI |
| Други | Други пътища | Връща `404` `{ error: "not_found" }` |

#### Автоматизирани тестове и публикуване

`./test.js` последователно изпълнява три проверки: компилира и удостоверява намаляването на размера, статично проверява 5-те експорта на `wasm:js-string` и константите на `wasm:js/string-constants`, стартира `workerd` и локалния TCP echo сървър и изпълнява всички HTTP/JSPI/TCP тестови случаи от `lib/cases.js`.

Онлайн разгръщането се извършва директно чрез Cloudflare Workers REST API v4 от `./dist.js` и `lib/cloudflare.js`, без да е необходимо да се инсталира `wrangler`. Преди разгръщането експортирай `CF_ID` и `CF_TOKEN` в `~/.config/token/cf.js` (или посочи друг път чрез `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token с права за редактиране на Workers";
```

След изпълнението на `./dist.js` скриптът прекомпилира и оптимизира `.wasm`, качва `mooncf-upstream` и `mooncf-app`, свързва ги с `UPSTREAM`, активира поддомейните им в `workers.dev` и след това изпълнява валидирането `onlineCases` спрямо онлайн адресите.

#### Често използвани команди

| Команда | Описание |
| --- | --- |
| `bun install` | Инсталиране на зависимостите (включително `workerd`) |
| `./build.js` | Построяване, оптимизация и извеждане на `.wasm` и размера в Brotli |
| `./test.js` | Стартиране на тестове за построяването, статичните imports и локалната интеграция |
| `./dev.js` | Стартиране на локален `workerd` (`127.0.0.1:8787`) и TCP echo услуга (`127.0.0.1:19999`) |
| `./dist.js` | Публикуване в Cloudflare и изпълнение на онлайн валидирането |
| `CF_TEST_TCP=1 ./dist.js` | Публикуване и принудително изпълнение на онлайн TCP валидирането |

## V. Следваща стъпка

Настоящият проект вече потвърди начина на взаимодействие между `wasm-gc`, JS String Builtins, JSPI и `cloudflare:sockets`. Планираме да разширим възможностите му до самостоятелни клиентски библиотеки за PostgreSQL и Redis:

1. **Слой за предаване на байтови потоци (`mooncf/socket`)**: Преобразуване на сегашното еднократно текстово заявяване в мост за двупосочно четене и запис на бинарни байтови потоци (`Bytes` / `Uint8Array`) чрез постоянна връзка, с поддръжка на `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` за надграждане и обработка на изтичане на времето.
2. **Redis клиент (`mooncf/redis`)**: Реализиране на потоково разглеждане и кодиране на RESP2 / RESP3 изцяло в MoonBit, с поддръжка на `AUTH` / `HELLO`, често използвани команди за KV/Hash/List/ZSet, Pipeline и `MULTI` / `EXEC`.
3. **PostgreSQL клиент (`mooncf/pg`)**: Реализиране на Wire Protocol v3 изцяло в MoonBit, включително `SSLRequest`, `StartupMessage`, удостоверяване чрез Cleartext / MD5 / SCRAM-SHA-256, параметризирани заявки чрез Simple/Extended Query, транзакции и декодиране на често използвани типове.

## VI. Материали за справка

- [Официалният блог на MoonBit: Обяснение за поддръжката на JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Официалната документация на MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Репозиториумът с предложението за WebAssembly GC](https://github.com/WebAssembly/gc)
- [Предложението за WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Предложението за WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Официалният блог на V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Репозиториумът с отворен код на Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Документация на Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Документация на Cloudflare Workers: Флагове за съвместимост](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Онлайн демонстрационен адрес на mooncf](https://mooncf-app.5kk.workers.dev/)
