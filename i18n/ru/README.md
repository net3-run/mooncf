# mooncf

Минимальный практический проект MoonBit `wasm-gc` с отдельным `workerd`. На данный момент реализованы HTTP-маршрутизация, нулевое копирование строк через JS String Builtins, асинхронный `fetch` через JSPI и TCP-соединения через `cloudflare:sockets`. После оптимизации размер `.wasm` составляет 4.0 КБ (1.8 КБ после сжатия Brotli).

На этой базе следующим шагом проекта станет создание нативных библиотек подключения к PostgreSQL (Wire Protocol v3) и Redis (RESP2 / RESP3) для MoonBit `wasm-gc` на основе Cloudflare `connect()`.

## 1. Предпосылки

Cloudflare Workers и их среда выполнения с открытым исходным кодом `workerd` работают на изоляторах V8 и накладывают строгие ограничения на размер скриптов и время холодного старта. Внедрение языков, отличных от JavaScript, в такой среде ранее упиралось в три основные проблемы:

- **Размер среды выполнения**: языки с механизмом сборки мусора (например, Go) обычно требуют встраивания среды выполнения и GC в `.wasm`, что приводит к увеличению размера до нескольких МБ. Хотя Rust имеет меньший размер, в бизнес-логике приходится работать с моделью владения и связующим кодом `wasm-bindgen`.
- **Затраты на кодирование и декодирование строк**: в традиционном Wasm отсутствуют нативные типы строк, поэтому при каждой передаче строки между JS и Wasm требуется преобразование между UTF-8 и UTF-16 с копированием данных в линейной памяти.
- **Адаптация асинхронного ввода-вывода**: периферийная логика в значительной степени зависит от `fetch` и сетевых подключений. Традиционный синхронный Wasm не может напрямую ожидать `Promise` из JS, а использование Asyncify для вставки точек приостановки увеличивает размер итогового продукта.

MoonBit в сочетании с тремя особенностями WebAssembly решает все три указанных проблемы:

- **WasmGC**: компоновка объектов и сборка мусора полностью делегируются хостовой среде V8, поэтому нет необходимости встраивать среду выполнения в `.wasm`.
- **JS String Builtins**: благодаря `wasm:js-string` и `wasm:js/string-constants` тип `String` в MoonBit напрямую соответствует объектам строк JS в V8, что обеспечивает передачу параметров и возврат результатов без копирования.
- **JSPI (JavaScript Promise Integration)**: с помощью `WebAssembly.Suspending` и `WebAssembly.promising` V8 приостанавливает и возобновляет стек вызовов Wasm, позволяя MoonBit вызывать асинхронные API хоста с помощью обычного синхронного кода.

Ранее `workerd` при загрузке статических `.wasm`-модулей не передавал параметры компиляции, необходимые для JS String Builtins, из-за чего инициализация модулей с `wasm:js-string` завершалась неудачей. В новой версии `workerd` (проверенная версия — `workerd@1.20261216.1` / V8 `16.0.141.12`) добавлен флаг совместимости `wasm_esm_integration_builtins`, а также реализована нативная поддержка JSPI, благодаря чему эта связка теперь полностью работает как локально, так и в продакшене.

## 2. Цели

1. Предоставить минимальный шаблон проекта MoonBit `wasm-gc` + `workerd`, который можно легко разбирать и повторно использовать.
2. Проверить нулевое копирование при взаимодействии строк через JS String Builtins для ASCII, китайских символов и эмодзи в виде суррогатных пар.
3. Проверить асинхронный `fetch` и исходящие TCP-соединения через `cloudflare:sockets` с использованием моста JSPI.
4. Предоставить параметры оптимизации размера с помощью `moon-wasm-opt`, локальные автоматизированные тесты и скрипты публикации через Cloudflare API, чтобы заложить основу для последующей реализации библиотек подключения к PostgreSQL и Redis.

## 3. Архитектура и инструментарий

### Схема вызовов

```mermaid
flowchart TD
    Client["HTTP-клиент (curl / браузер)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-маршрутизация"]
        WasmJS["src/worker/wasm.js — обертка для JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 КБ)"]
        Upstream["src/worker/upstream.js — привязка к сервису UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"вызов экспортируемой функции"| WasmJS
        WasmJS <-->|"нулевое копирование String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (приостановка/возобновление через JSPI)"| Upstream
        Wasm -.->|"env.tcp (приостановка/возобновление через JSPI)"| TcpJS
    end

    TcpJS -->|"исходящий TCP через connect()"| TcpSrv["TCP-сервис (127.0.0.1:19999 / публичный доступ)"]
```

`index.js` отвечает за прием запросов и их маршрутизацию, `wasm.js` — за инициализацию `.wasm` и создание моста для асинхронных возможностей через JSPI, а обработка строк и сборка результатов выполняются в `_build/mooncf.wasm`.

### Перечень директорий

**Исходный код MoonBit (`src/`)**

- `src/moon.pkg`: конфигурация корневого пакета, объявление типа `foreign_library` и параметров линковки для `wasm-gc`
- `src/app.mbt`: экспортирует `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` и `moon.pkg` — конкатенация строк и анализ Unicode
- `src/fetch/`: `fetch.mbt` и `moon.pkg` — импорт `env.fetch` и возврат сводки ответа
- `src/tcp/`: `tcp.mbt` и `moon.pkg`, импортирует `env.tcp` и возвращает сводку TCP-ответа

**Слой хоста Worker (`src/worker/`)**

- `src/worker/index.js`: точка входа `workerd` и маршрутизация HTTP
- `src/worker/wasm.js`: инициализация WASM и обёртка `fetch` / `tcp` через JSPI
- `src/worker/tcp.js`: реализация чтения и записи через `connect()` из `cloudflare:sockets`
- `src/worker/upstream.js`: upstream-Worker с задержкой через `scheduler.wait()`

**Конфигурация и скрипты (корневая директория и `lib/`)**

- `workerd.capnp`: локальная автономная конфигурация `workerd`
- `moon.mod`, `package.json`: список модулей MoonBit и зависимостей Bun
- `build.js` / `lib/build.js`: компиляция MoonBit, сжатие с помощью `moon-wasm-opt` и статистика объёма с Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: проверка статических импортов и интеграционные тесты `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: запуск локального `workerd` и TCP-эхо-сервиса
- `dist.js` / `lib/cloudflare.js`: загрузка Worker через Cloudflare API и онлайн-проверка

### Версии инструментария

| Инструмент | Версия |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Пошаговое руководство

### Шаг 1: Запуск

После установки зависимостей выполните `./test.js`, чтобы убедиться, что MoonBit, Bun и `workerd` на вашем компьютере корректно взаимодействуют:

```sh
bun install
./test.js
```

При успешном тестировании выводится следующее:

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

Если требуется вручную отправить запросы к различным маршрутам, запустите `./dev.js` для запуска локального сервиса. Этот скрипт будет одновременно слушать `127.0.0.1:8787` (HTTP) и `127.0.0.1:19999` (TCP-эхо):

```sh
./dev.js
```

Затем можно проверить интерфейсы с помощью `curl`:

```sh
# Состояние выполнения, экспортируемых функций и поддержки JSPI
curl http://127.0.0.1:8787/

# Передаётся параметр на китайском, возвращается приветственная строка
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Анализ строки, смешанной с ASCII, китайскими символами и эмодзи
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Обратная связь с многострочным текстом через POST
curl -X POST --data-binary 'line1
Привет 👋' http://127.0.0.1:8787/echo

# Асинхронный запрос к upstream-интерфейсу с задержкой через JSPI
curl 'http://127.0.0.1:8787/fetch'

# Запрос к локальному TCP-эхо-сервису на порту 19999 через JSPI и connect()
curl 'http://127.0.0.1:8787/tcp'

# Отправка исходного HTTP/1.0-запроса на example.com:80 через TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Код репозитория также развёрнут по адресу <https://mooncf-app.5kk.workers.dev/>. Замените `http://127.0.0.1:8787` в приведённых выше командах на онлайн-адрес, чтобы получить прямой доступ (ограничения онлайн-TCP описаны в шаге 4).

### Шаг 2: Нулевое копирование строк (JS String Builtins)

Без JS String Builtins обмен строками между JS и WASM требует кодирования, преобразования и копирования через линейную память. После включения этой функции `String` в MoonBit напрямую соответствует нативной ссылке на строку JS в V8, поэтому передача параметров функций, возврат значений и конкатенация строк больше не копируют данные в линейную память.

Конфигурационный файл корневого пакета `src/moon.pkg` выглядит так:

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

`foreign_library` указывает, что корневой пакет компилируется в библиотечный модуль, вызываемый хостом. Подпакеты `src/text/moon.pkg`, `src/fetch/moon.pkg` и `src/tcp/moon.pkg` объявлены как `pkgtype(kind: "library")` и настроены с одинаковыми параметрами линковки `wasm-gc`.

В `src/app.mbt` используется `#export_name(...)` для экспорта входной функции, а в `src/text/text.mbt` напрямую применяются стандартные методы работы со строками:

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

При передаче `"Hello 世界 👋"` маршрут `/analyze` возвращает `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Эмодзи `👋` занимает 2 кодовые единицы UTF-16, поэтому `length()` равен `11`, а `char_length()`, считающий символы по их кодовым точкам Unicode, — `10`. Функция `rev()` также не нарушает пары суррогатов.

На стороне хоста необходимо включить флаг совместимости в `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Без этого флага `workerd` будет искать `wasm:js-string` как обычный импорт, что приведёт к ошибке инициализации.

С помощью `lib/wasm.js` можно проанализировать `_build/mooncf.wasm` и увидеть все статические импорты:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 глобальных констант строк
```

Однако при доступе к `GET /` во время выполнения `workerd` метод `WebAssembly.Module.imports()` вернёт только `env`, поскольку встроенные функции и константы строк уже предоставлены непосредственно встраивающей стороной.

### Шаг 3: Асинхронный `fetch` (JSPI)

В `moonbitlang/core/async` пока отсутствует реализация цикла событий для `wasm-gc`, поэтому прямой вызов `@async.sleep` приведёт к ошибке `sleep() is unimplemented on WASM backend`. В данном проекте для подключения асинхронного ввода-вывода используется JSPI: на стороне MoonBit сохраняется синхронный стиль написания функций, а во время ожидания V8 приостанавливает и возобновляет стек вызовов WASM.

Сначала в `src/fetch/fetch.mbt` объявите импорт функции хоста `env.fetch` в соответствии с синхронной сигнатурой:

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

Затем в `src/worker/wasm.js` добавьте обёртки JSPI с обеих сторон: асинхронный импорт оберните в `WebAssembly.Suspending`, а асинхронную точку входа экспортируйте через `WebAssembly.promising` как функцию, возвращающую `Promise`:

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

Для проверки процесса приостановки и возобновления `src/worker/upstream.js` использует `await scheduler.wait(ms)` для создания реальной асинхронной задержки:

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

При запросе `/fetch?path=/delay?ms=300&text=...` V8 через `fetchSummary` переходит в Wasm и вызывает `host_fetch`; попав в импорт `Suspending`, текущий стек приостанавливается. Когда `upstream.js` возвращает ответ, V8 возобновляет стек, продолжает выполнение `summarize` и в итоге разрешает `Promise`.

### Шаг 4: нативный TCP (`cloudflare:sockets`)

Исходящий TCP использует тот же механизм JSPI. В `src/tcp/tcp.mbt` объявлен импорт `host_tcp`, который отрезает первые 64 символа и возвращает сводку:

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

`src/worker/tcp.js` вызывает `connect()` из Cloudflare Workers для установления соединения и чтения/записи потоковых данных; лимит одного чтения — `MAX_BYTES = 65536`, а по завершении сокет закрывается в блоке `finally`:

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

В `src/worker/wasm.js` `tcpExchange` обёрнута в `try/catch`; при исключении соединения в MoonBit возвращается `"TCP_ERROR: <сообщение об ошибке>"`.

Для локального запуска необходимо разрешить `workerd` доступ к локальному loopback и сети. В `workerd.capnp` настроен сервис `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Сопутствующий скрипт `lib/tcp-server.js` слушает `127.0.0.1:19999`, при получении данных отправляет обратно `"echo:" + payload` и закрывает соединение. При запуске `workerd` локально все тесты `/tcp` проходят успешно; текущий тестовый аккаунт при выполнении `connect()` в продакшене Cloudflare возвращает `TCP_ERROR: proxy request failed`, поэтому `./dist.js` по умолчанию пропускает проверку TCP в продакшене — её можно принудительно запустить командой `CF_TEST_TCP=1 ./dist.js`.

### Шаг 5: оптимизация размера (`moon-wasm-opt`)

После компиляции в режиме `release` `lib/build.js` вызывает встроенный в инструментарий MoonBit `moon-wasm-opt` (Binaryen 125) для вторичной оптимизации:

| Этап | Размер |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| `release + moon-wasm-opt` | `4.0 KB` (
| После сжатия Brotli | `1.8 KB` |

Команда приведена ниже:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Действия параметров разделены на три группы:

- `--enable-gc --enable-reference-types --enable-multivalue`: включает WasmGC, ссылочные типы и поддержку многозначных возвращаемых значений.
- `-O4 --converge`: оптимизация максимального уровня с итерацией до тех пор, пока размер не перестанет меняться.
- `--strip-debug --strip-producers --strip-target-features`: удаляет отладочную информацию и сегменты метаданных, не относящиеся ко времени выполнения.

Два класса pass нельзя включать: `--gto` / `--remove-unused-types` / `--type-merging` требуют предположения `--closed-world` и сломают библиотечные модули с хостовыми `imports`; `--minify-imports` переименует импорты, нарушив соглашения о модулях и встроенных привязках в `workerd`.

### Шаг 6: маршрутизация, тестирование и выпуск

#### HTTP-маршрутизация

| Метод | Путь | Описание |
| --- | --- | --- |
| `GET` | `/` | Информация о рантайме, wasm exports и поддержке JSPI |
| `GET` | `/hello?name=World` | Строка передаётся в MoonBit для формирования приветствия и возвращается |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Длина UTF-16, число кодовых точек, первый символ, первые 3 символа, результат реверса |
| `POST` | `/echo` | Строка из тела запроса возвращается как есть (методы, отличные от POST, возвращают `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit через JSPI вызывает `UPSTREAM.fetch` на вышестоящем уровне |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit через JSPI вызывает `cloudflare:sockets` |
| Прочее | Прочие пути | Возвращает `404` `{ error: "not_found" }` |

#### Автоматизированное тестирование и выпуск

`./test.js` последовательно выполняет три шага проверки: сборка и проверка уменьшения размера, статическая проверка 5 экспортов `wasm:js-string` и констант `wasm:js/string-constants`, запуск `workerd` и локального TCP echo-сервиса для выполнения всех HTTP/JSPI/TCP-сценариев из `lib/cases.js`.

Продакшен-деплой выполняется `./dist.js` и `lib/cloudflare.js` напрямую через Cloudflare Workers REST API v4, установка `wrangler` не требуется. Перед деплоем экспортируйте `CF_ID` и `CF_TOKEN` в `~/.config/token/cf.js` (или укажите путь через `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token с правами на редактирование Workers";
```

После выполнения `./dist.js` скрипт заново компилирует и оптимизирует `.wasm`, загружает `mooncf-upstream` и `mooncf-app`, привязывает `UPSTREAM`, включает поддомены `workers.dev` для обоих, затем выполняет проверку `onlineCases` по production-адресам.

#### Основные команды

| Команда | Описание |
| --- | --- |
| `bun install` | Установить зависимости (включая `workerd`) |
| `./build.js` | Собрать, оптимизировать и вывести размер `.wasm` и Brotli |
| `./test.js` | Запустить сборку, статические imports и локальные интеграционные тесты |
| `./dev.js` | Запустить локальный `workerd` (`127.0.0.1:8787`) и TCP echo-сервис (`127.0.0.1:19999`) |
| `./dist.js` | Опубликовать в Cloudflare и запустить production-проверку |
| `CF_TEST_TCP=1 ./dist.js` | Опубликовать и принудительно запустить production-проверку TCP |

## 5. Дальнейшие планы

Текущий проект подтвердил взаимодействие `wasm-gc`, JS String Builtins, JSPI и `cloudflare:sockets`; в дальнейшем на этой основе планируется расширить функциональность в виде независимых клиентских библиотек PostgreSQL и Redis:

1. **Слой передачи байтового потока (`mooncf/socket`)**: преобразовать текущий одноразовый текстовый запрос в мост чтения/записи для долгоживущего бинарного байтового потока (`Bytes` / `Uint8Array`), с поддержкой `secureTransport: "off" | "on" | "starttls"`, апгрейдом `socket.startTls()` и обработкой тайм-аутов.
2. **Клиент Redis (`mooncf/redis`)**: потоковый пар
3. **Клиент PostgreSQL (`mooncf/pg`)**: реализация Wire Protocol v3 на чистом MoonBit, включая `SSLRequest`, `StartupMessage`, аутентификацию Cleartext / MD5 / SCRAM-SHA-256, параметризованные запросы Simple/Extended Query, транзакции и декодирование распространённых типов.

## VI. Справочные материалы

- [Официальный блог MoonBit: поддержка JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Официальная документация MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Репозиторий предложения WebAssembly GC](https://github.com/WebAssembly/gc)
- [Предложение WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Предложение WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Официальный блог V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Открытый репозиторий Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Документация Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Документация Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Адрес онлайн-демо mooncf](https://mooncf-app.5kk.workers.dev/)
