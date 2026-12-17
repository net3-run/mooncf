# mooncf

Мінімальний практичний проєкт на MoonBit `wasm-gc` та автономному `workerd`. Наразі реалізовано HTTP-маршрутизацію, нульове копіювання рядків через JS String Builtins, асинхронний `fetch` через JSPI та TCP-з'єднання через `cloudflare:sockets`; після оптимізації розмір `.wasm` становить 4,0 КБ (1,8 КБ після стиснення Brotli).

На цій базі наступний крок проєкту — створення нативних бібліотек з'єднань для PostgreSQL (Wire Protocol v3) та Redis (RESP2 / RESP3), які базуються на обгортці `connect()` Cloudflare для MoonBit `wasm-gc`.

## І. Контекст

Cloudflare Workers та його відкритий рантайм `workerd` працюють на V8 Isolates і мають суворі обмеження щодо розміру пакету скриптів і тривалості холодного запуску. Впровадження не-JavaScript мови в такому середовищі історично стикалося з трьома основними перешкодами:

- **Розмір рантайму**: мови з збором сміття (наприклад, Go) зазвичай вимагають вбудовувати рантайм і GC у `.wasm`, тому розмір сягає кількох МБ; Rust, хоча й менший, потребує в бізнес-логіці обробки власності та «клію» `wasm-bindgen`.
- **Накладні витрати на кодування/декодування рядків**: у традиційному Wasm немає вбудованого типу рядка, тому щоразу при передачі рядків між JS і Wasm необхідно виконувати перетворення UTF-8 / UTF-16 і копіювання пам'яті у лінійній пам'яті.
- **Адаптація асинхронного I/O**: гранична логіка значною мірою покладається на `fetch` і мережеві з'єднання; традиційний синхронний Wasm не може безпосередньо очікувати на JS `Promise`, а заміна на інструментацію Asyncify лише збільшує розмір артефакту.

MoonBit разом із трьома можливостями WebAssembly водночас вирішує ці три категорії проблем:

- **WasmGC**: розміщення об'єктів і збирання сміття безпосередньо покладаються на хостовий рушій V8, тому вбудовувати середовище виконання в `.wasm` не потрібно.
- **JS String Builtins**: за допомогою `wasm:js-string` і `wasm:js/string-constants` тип `String` MoonBit безпосередньо відповідає JS-об'єктам рядків у V8, що забезпечує передавання аргументів і повернення результатів без копіювання.
- **JSPI (JavaScript Promise Integration)**: за допомогою `WebAssembly.Suspending` і `WebAssembly.promising` рушій V8 призупиняє та відновлює стек викликів Wasm, завдяки чому MoonBit може викликати асинхронні API хоста звичайним синхронним способом.

Ранні версії `workerd` при завантаженні статичних модулів `.wasm` не передавали параметри компіляції, необхідні для JS String Builtins, через що інстанціювання модулів із `wasm:js-string` завершувалося помилкою. У новій версії `workerd` (перевірена в цій статті версія `workerd@1.20261216.1` / V8 `16.0.141.12`) додано прапор сумісності `wasm_esm_integration_builtins`, а також реалізовано JSPI на рівні платформи, завдяки чому ця комбінація повністю працює як локально, так і в продакшені.

## II. Цілі

1. Надати мінімальний шаблон проєкту MoonBit `wasm-gc` + `workerd`, який можна безпосередньо розбирати й повторно використовувати.
2. Перевірити обмін без копіювання через `JS String Builtins` для ASCII, китайських символів та супроводникових пар емоцій.
3. Перевірити мостове з'єднання асинхронного `fetch` і вихідних TCP-з'єднань `cloudflare:sockets` через JSPI.
4. Навести параметри скорочення розміру для `moon-wasm-opt`, локальні автоматизовані тести та скрипт публікації через Cloudflare API, щоб закласти основу для подальшого інкапсулювання бібліотек підключення до PostgreSQL / Redis.

## III. Структура та інструментарій

### Схема викликів

```mermaid
flowchart TD
    Client["HTTP-клієнт (curl / браузер)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-маршрутизація"]
        WasmJS["src/worker/wasm.js — обгортка JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — прив'язка служби UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"виклик експортованої функції"| WasmJS
        WasmJS <-->|"рядок без копіювання (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (призупинення/відновлення через JSPI)"| Upstream
        Wasm -.->|"env.tcp (призупинення/відновлення через JSPI)"| TcpJS
    end

    TcpJS -->|"connect() — вихідне TCP"| TcpSrv["TCP-служба (127.0.0.1:19999 / публічна мережа)"]
```

`index.js` відповідає за приймання запитів і маршрутизацію, `wasm.js` — за інстанціювання `.wasm` і мостове з'єднання асинхронних можливостей через JSPI, а оброблення рядків і складання результатів виконуються в `_build/mooncf.wasm`.

### Перелік каталогів

**Вихідний код MoonBit (`src/`)**

- `src/moon.pkg`: конфігурація кореневого пакета, що оголошує тип `foreign_library` і параметри зв'язування `wasm-gc`
- `src/app.mbt`: експортує `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` і `moon.pkg` — об'єднання рядків і аналіз Unicode
- `src/fetch/`: `fetch.mbt` і `moon.pkg` — імпортує `env.fetch` і повертає зведення відповіді
- `src/tcp/`: `tcp.mbt` та `moon.pkg`, імпортує `env.tcp` і повертає зведення TCP-відповіді

**Рівень хоста Worker (`src/worker/`)**

- `src/worker/index.js`: точка входу `workerd` та маршрутизація HTTP
- `src/worker/wasm.js`: інстанціює wasm та обгортає `fetch` / `tcp` за допомогою JSPI
- `src/worker/tcp.js`: реалізація читання та запису через `connect()` у `cloudflare:sockets`
- `src/worker/upstream.js`: упстрим-Worker із затримкою `scheduler.wait()`

**Конфігурація та скрипти (кореневий каталог і `lib/`)**

- `workerd.capnp`: локальна незалежна конфігурація `workerd`
- `moon.mod`, `package.json`: списки модулів MoonBit та залежностей Bun
- `build.js` / `lib/build.js`: компіляція MoonBit, стиснення `moon-wasm-opt` та статистика розміру Brotli
- Перевірка статичних imports та інтеграційне тестування `workerd`
- Запуск локального `workerd` і TCP echo-сервісу
- Завантаження Worker через Cloudflare API та онлайн-перевірка

### Версії інструментарію

| Інструмент | Версія |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## IV. Діємо крок за кроком

### Крок 1: Спочатку запустимо все

Після встановлення залежностей запустіть `./test.js`, щоб переконатися, що MoonBit, Bun і `workerd` на цьому комп'ютері коректно взаємодіють:

```sh
bun install
./test.js
```

Після успішного проходження тестів виводиться таке:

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

Якщо потрібно вручну надсилати запити до кожного маршруту, запустіть `./dev.js` для запуску локального сервісу. Цей скрипт одночасно прослуховує `127.0.0.1:8787`（HTTP）і `127.0.0.1:19999`（TCP echo）:

```sh
./dev.js
```

Після цього можна перевірити інтерфейс за допомогою `curl`:

```sh
# Стан підтримки часу виконання, експортованих функцій і JSPI
curl http://127.0.0.1:8787/

# Передання китайських параметрів і повернення вітального рядка
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Аналіз рядка, що містить ASCII, китайські символи та емодзі
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Відправка і повернення багаторядкового тексту через POST
curl -X POST --data-binary 'line1
Привіт 👋' http://127.0.0.1:8787/echo

# Асинхронний запит до інтерфейсу з затримкою через JSPI
curl 'http://127.0.0.1:8787/fetch'

# Запит до локального TCP echo-сервісу на порту 19999 через JSPI та connect()
curl 'http://127.0.0.1:8787/tcp'

# Відправка необробленого запиту HTTP/1.0 до example.com:80 через TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Код репозиторію також розгорнуто за адресою <https://mooncf-app.5kk.workers.dev/>. Щоб отримати до нього прямий доступ, замініть `http://127.0.0.1:8787` у наведених вище командах на онлайн-адресу (обмеження онлайн-TCP описано в кроці 4).

### Крок 2: нульове копіювання рядків (вбудовані функції JS String)

Без вбудованих функцій JS String для обміну рядками між JS і Wasm потрібне кодування, декодування та копіювання через лінійну пам'ять. Після увімкнення цієї функції `String` у MoonBit безпосередньо відповідає посиланню на рідний рядок JS у V8, тому під час передавання параметрів функцій, повернення значень і конкатенації рядків більше не потрібно копіювати дані з лінійної пам'яті.

Конфігураційний файл кореневого пакета `src/moon.pkg` має такий вигляд:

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

`foreign_library` означає, що кореневий пакет компілюється в бібліотечний модуль, який може викликати хост. Підпакети `src/text/moon.pkg`, `src/fetch/moon.pkg` і `src/tcp/moon.pkg` оголошено як `pkgtype(kind: "library")` і налаштовано з однаковими параметрами зв'язування `wasm-gc`.

`src/app.mbt` використовує `#export_name(...)` для експорту вхідної функції, а `src/text/text.mbt` безпосередньо застосовує стандартні методи роботи з рядками:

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

Під час передавання `"Hello 世界 👋"` функція `/analyze` повертає `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Емодзі `👋` займає 2 кодові одиниці UTF-16, тому `length()` дорівнює `11`, а `char_length()`, що обчислюється за кількістю кодових точок Unicode, — `10`; функція `rev()` також не порушує пару сурогатів.

На стороні хоста необхідно увімкнути прапор сумісності у файлі `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Якщо цей прапор відсутній, `workerd` сприйматиме `wasm:js-string` як звичайний import і шукатиме його відповідно до стандартних правил, унаслідок чого створення екземпляра завершиться невдачею.

За допомогою `lib/wasm.js` можна проаналізувати `_build/mooncf.wasm` і побачити всі статичні imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 глобальних констант рядків
```

Під час доступу до `GET /` у середовищі `workerd` функція `WebAssembly.Module.imports()` повертатиме лише `env`, оскільки вбудовані функції та константи рядків уже надані безпосередньо embedderом.

### Крок 3: асинхронний `fetch` (JSPI)

У `moonbitlang/core/async` наразі немає реалізації циклу подій для `wasm-gc`, тому прямий виклик `@async.sleep` спричиняє помилку `sleep() is unimplemented on WASM backend`. У цьому проєкті для підключення асинхронного I/O використовується JSPI: на стороні MoonBit код функцій залишається синхронним, а під час очікування V8 призупиняє та відновлює стек викликів Wasm.

Спочатку в `src/fetch/fetch.mbt` оголосіть функцію імпорту хоста `env.fetch` за синхронною сигнатурою:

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

Далі з обох боків у `src/worker/wasm.js` підготуйте обгортки JSPI: асинхронний імпорт оберніть через `WebAssembly.Suspending`, а асинхронну точку входу експортуйте за допомогою `WebAssembly.promising` як функцію, що повертає `Promise`:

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

Щоб перевірити процес призупинення та відновлення, у `src/worker/upstream.js` використано `await scheduler.wait(ms)` для створення справжньої асинхронної затримки:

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

Під час запиту `/fetch?path=/delay?ms=300&text=...` V8 через `fetchSummary` переходить у Wasm, викликає `host_fetch`, який потрапляє в імпорт `Suspending` і призупиняє поточний кадр стека; коли `upstream.js` повертає відповідь, V8 відновлює кадр стека, продовжує виконання `summarize` і нарешті реалізує `Promise`.

### Крок 4: рідний TCP (`cloudflare:sockets`)

Для вихідного TCP використовується той самий механізм JSPI. У `src/tcp/tcp.mbt` оголошено імпорт `host_tcp` та повернуто зведення, урізавши перші 64 символи:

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

У `src/worker/tcp.js` викликано `connect()` із Cloudflare Workers для встановлення з'єднання та читання й запису потокових даних; максимальний обсяг за одне зчитування становить `MAX_BYTES = 65536`, а в блоці `finally` закривається сокет:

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

У `src/worker/wasm.js` для `tcpExchange` додано `try/catch`; за виникнення винятку підключення до MoonBit повертається `"TCP_ERROR: <повідомлення про помилку>"`.

Для локального запуску потрібно надати `workerd` доступ до локального loopback-інтерфейсу та мережі. У `workerd.capnp` налаштовано службу `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Супровідний `lib/tcp-server.js` прослуховує `127.0.0.1:19999`, після отримання даних надсилає назад `"echo:" + payload` і закриває з'єднання. У автономному локальному `workerd` усі тести `/tcp` проходять успішно; поточний тестовий обліковий запис на продуктивному Cloudflare при виконанні `connect()` повертає `TCP_ERROR: proxy request failed`, тому `./dist.js` за замовчуванням пропускає перевірку TCP в онлайн-середовищі; примусовий запуск можливий командою `CF_TEST_TCP=1 ./dist.js`.

### Крок 5: оптимізація розміру (`moon-wasm-opt`)

`lib/build.js` після компіляції у режимі `release` викликає `moon-wasm-opt` (Binaryen 125), що входить до інструментарію MoonBit, для повторної оптимізації:

| Етап | Розмір |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (зменшення на 2.2 KB, зниження на 35,9%) |
| Після стиснення Brotli | `1.8 KB` |

Використовуються такі команди:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Призначення параметрів поділено на три групи:

- `--enable-gc --enable-reference-types --enable-multivalue`: увімкнути підтримку WasmGC, типів посилань та множинного повернення значень.
- `-O4 --converge`: оптимізація найвищого рівня з ітераціями, доки розмір більше не змінюється.
- `--strip-debug --strip-producers --strip-target-features`: видалити дані для налагодження та сегменти метаданих, не потрібні під час виконання.

Дві категорії pass не можна увімкнути: `--gto` / `--remove-unused-types` / `--type-merging` вимагають припущення `--closed-world` і порушать бібліотечні модулі з `imports` хост-об'єктів; `--minify-imports` змінює імена імпортів, порушуючи домовленості `workerd` щодо модулів і вбудованих прив'язок.

### Крок 6: маршрутизація, тестування та публікація

#### HTTP-мар

| Метод | Шлях | Опис |
| --- | --- | --- |
| `GET` | `/` | Інформація про середовище виконання, експорти wasm та підтримку JSPI |
| `GET` | `/hello?name=World` | Рядок передається в MoonBit, привітання об'єднується та повертається |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Довжина в UTF-16, кількість кодових точок, перший символ, перші 3 символи, результат перевертання |
| `POST` | `/echo` | Рядок тіла запиту повертається без змін (для не POST повертає `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit через JSPI викликає upstream `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit через JSPI викликає `cloudflare:sockets` |
| Інші | Інші шляхи | Повертає `404` `{ error: "not_found" }` |

#### Автоматизоване тестування та реліз

`./test.js` послідовно виконує три кроки перевірки: збирання та звірка скорочення розміру, статичний контроль 5 експорту `wasm:js-string` та констант `wasm:js/string-constants`, запуск `workerd` і локального TCP echo-сервісу для пропускання всіх тестових випадків HTTP/JSPI/TCP з `lib/cases.js`.

Розгортання у продакшн здійснюється через `./dist.js` та `lib/cloudflare.js`, які безпосередньо викликають Cloudflare Workers REST API v4, без потреби встановлювати `wrangler`. Перед розгортанням експортуйте `CF_ID` та `CF_TOKEN` у `~/.config/token/cf.js` (або вкажіть шлях через `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-токен із правами на редагування Workers";
```

Після виконання `./dist.js` скрипт повторно скомпілює й оптимізує `.wasm`, завантажить `mooncf-upstream` та `mooncf-app`, прив’яже їх до `UPSTREAM`, увімкне для обох субдомени `workers.dev`, а потім виконає перевірку `onlineCases` для онлайн-адрес.

#### Поширені команди

| Команда | Опис |
| --- | --- |
| `bun install` | Установити залежності (включно з `workerd`) |
| `./build.js` | Побудувати, оптимізувати й вивести розміри `.wasm` та Brotli |
| `./test.js` | Запустити побудову, статичні imports і локальні інтеграційні тести |
| `./dev.js` | Запустити локальний `workerd` (`127.0.0.1:8787`) і TCP-сервіс echo (`127.0.0.1:19999`) |
| `./dist.js` | Розгорнути на Cloudflare й запустити онлайн-перевірку |
| `CF_TEST_TCP=1 ./dist.js` | Розгорнути й примусово запустити онлайн-перевірку TCP |

## П’ять. Подальші плани

Наразі в проєкті вже перевірено взаємодію `wasm-gc`, JS String Builtins, JSPI та `cloudflare:sockets`. Надалі на цій основі планується розширити можливості й створити окремі клієнтські бібліотеки для PostgreSQL і Redis:

1. **Шар передавання потоку байтів (`mooncf/socket`)**: перетворити поточний одноразовий текстовий запит на міст для двостороннього читання й запису бінарних потоків байтів (`Bytes` / `Uint8Array`) через довготривале з’єднання, підтримуючи `secureTransport: "off" | "on" | "starttls"`, оновлення за допомогою `socket.startTls()` та обробку перевищення часу очікування.
2. **Клієнт Redis (`mooncf/redis`)**: повністю на MoonBit реалізувати потокове розбирання та кодування RESP2 / RESP3, підтримуючи `AUTH` / `HELLO`, поширені команди KV/Hash/List/ZSet, Pipeline та `MULTI` / `EXEC`.
3. **Клієнт PostgreSQL (`mooncf/pg`)**: повністю на MoonBit реалізувати Wire Protocol v3, включно з `SSLRequest`, `StartupMessage`, автентифікацією Cleartext / MD5 / SCRAM-SHA-256, параметризованими запитами у Simple/Extended Query, транзакціями та розбиранням поширених типів.

## Шість. Довідкові матеріали

- [Офіційний блог MoonBit: пояснення підтримки JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Офіційна документація MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Репозиторій пропозиції WebAssembly GC](https://github.com/WebAssembly/gc)
- [Пропозиція WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Пропозиція WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Офіційний блог V8: представляємо WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Репозиторій із відкритим кодом Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Документація Cloudflare Workers: TCP-сокети (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Документація Cloudflare Workers: прапори сумісності](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Онлайн-демонстрація mooncf](https://mooncf-app.5kk.workers.dev/)
