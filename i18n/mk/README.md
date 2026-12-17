# mooncf

Минимален практичен проект со MoonBit `wasm-gc` и независен `workerd`. Моментално се успешно реализирани HTTP-рутирањето, нула-префрлањето на стрингови со JS String Builtins, асинхроното `fetch` преку JSPI и TCP-врските преку `cloudflare:sockets`; по оптимизацијата `.wasm`-датотеката има големина 4.0 KB (1.8 KB по Brotli-компресија).

Врз оваа реперна точка, следниот чекор на проектот ќе биде создавање на native-библиотеки за PostgreSQL (Wire Protocol v3) и Redis (RESP2 / RESP3) конекции наменети за MoonBit `wasm-gc`, засновани врз Cloudflare `connect()`.

## 1. Контекст

Cloudflare Workers и неговиот отворен-изворен рунтајм `workerd` работат врз V8 Isolates и имаат строги ограничувања за големината на скриптниот пакет и времето на студено стартување. Во такво опкружување, воведувањето не-JavaScript јазици претходно главно запираше на три пречки:

- **Големината на рунтајмот**: Јазиците со собирање ѓубре (на пр. Go) обично мораат да го вградат рунтајмот заедно со GC во `.wasm`, со што големината често достигнува неколку MB; Rust има помала големина, но во бизнес-логиката мора да се обработува сопственоста и лепилниот код на `wasm-bindgen`.
- **Тарата за кодирање/декодирање на стрингови**: Традионалниот Wasm нема native тип за стрингови, па секогаш кога JS и Wasm разменуваат стрингови мора да се вршат UTF-8 / UTF-16 преобразби и мемориско копирање во линеарната меморија.
- **Прилагодување на асинхроното I/O**: Логиката на работната граница во голема мера зависи од `fetch` и мрежните врски; традиционалниот синхрон Wasm не може директно да чека JS `Promise`, а примената на Asyncify инструментација дополнително ја зголемува големината на производот.

MoonBit и три WebAssembly карактеристики истовремено ги решаваат сите три вида проблеми:

- **WasmGC**: Распоредот на објектите и собирањето ѓубре директно се преоставуваат на хост-енгинот V8, па не е потребно рунтајмот да се вградува во `.wasm`.
- **JS String Builtins**: Преку `wasm:js-string` и `wasm:js/string-constants`, MoonBit `String` директно одговара на JS-стринговите објекти во V8, овозможувајќи нула-префрлање при проследување и враќање на аргументи.
- **JSPI (JavaScript Promise Integration)**: Преку `WebAssembly.Suspending` и `WebAssembly.promising`, V8 го суспендира и го продолжува стекот на повици на Wasm, овозможувајќи MoonBit со обичен синхрон код да повикува асинхрони API-ја на хостот.

Во поранешните верзии `workerd` при вчитувањето статични `.wasm`-модули не ги пренесуваше потребните опции за компајлирање за JS String Builtins, поради што инстанцирањето на модули со `wasm:js-string` пропаѓаше. Новата верзија на `workerd` (потврдена верзија во овој текст: `workerd@1.20261216.1` / V8 `16.0.141.12`) додаде компатибилносни флаг `wasm_esm_integration_builtins` и истовремено нуди native поддршка за JSPI, со што оваа комбинација целосно работи и локално и во продукција.

## 2. Цели

1. Да се обезбеди минимален шаблон на проект со MoonBit `wasm-gc` + `workerd`, директно разградив и користлив повторно.
2. Да се потврди нула-префрлањето со `JS String Builtins` за ASCII, кинески знаци и Emoji-заменски парови.
3. Да се потврди асинхроното поврзување преку JSPI со `fetch` и излезните TCP-врски преку `cloudflare:sockets`.
4. Да се обезбедат параметри за намалување на големината со `moon-wasm-opt`, локални автоматизирани тестови и скрипта за објавување преку Cloudflare API, со што ќе се постави основа за подоцнежните библиотеки за PostgreSQL / Redis конекции.

## 3. Структура и алатки

### Односи на повици

```mermaid
flowchart TD
    Client["HTTP-клиент (curl / прелистувач)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-рутирање"]
        WasmJS["src/worker/wasm.js — JSPI обвивка (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"повикува извезена функција"| WasmJS
        WasmJS <-->|"String со нула-префрлање (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI суспендирање/продолжување)"| Upstream
        Wasm -.->|"env.tcp (JSPI суспендирање/продолжување)"| TcpJS
    end

    TcpJS -->|"connect() излезна TCP-врска"| TcpSrv["TCP-сервис (127.0.0.1:19999 / јавна мрежа)"]
```

`index.js` прима барања и ги распределува според рутите, `wasm.js` го инстанцира `.wasm` и преку JSPI ги поврзува асинхроните можности; обработката на стрингови и составувањето на резултатите се извршуваат во `_build/mooncf.wasm`.

### Список на директориуми

**Изворен код на MoonBit (`src/`)**

- `src/moon.pkg`: конфигурација на коренскиот пакет, прогласува тип `foreign_library` и опции за поврзување со `wasm-gc`
- `src/app.mbt`: извезува `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` и `moon.pkg`, спојување на стрингови и Unicode-анализа
- `src/fetch/`: `fetch.mbt` и `moon.pkg`, увезување на `env.fetch` и враќање резиме на одговорот
- `src/tcp/`: `tcp.mbt` и `moon.pkg`, увезува `env.tcp` и враќа резиме на TCP-одговорот

**Хост-слој на Worker (`src/worker/`)**

- `src/worker/index.js`: влезна точка на `workerd` и HTTP-рутирање
- `src/worker/wasm.js`: инстанцира wasm и ги завиткува `fetch` / `tcp` со JSPI
- `src/worker/tcp.js`: имплементација на читање/ пишување преку `connect()` на `cloudflare:sockets`
- `src/worker/upstream.js`: надгорен Worker со доцнење преку `scheduler.wait()`

**Конфигурација и скрипти (коренски каталог и `lib/`)**

- `workerd.capnp`: локална независна конфигурација на `workerd`
- `moon.mod`, `package.json`: список на MoonBit-модули и Bun-зависности
- `build.js` / `lib/build.js`: компилација на MoonBit, компресија со `moon-wasm-opt` и статистика за Brotli-големина
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: проверка на статички imports и интеграциски тестови за `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: стартување на локален `workerd` и TCP echo-сервис
- `dist.js` / `lib/cloudflare.js`: пренесување на Worker преку Cloudflare API и онлајн верификација

### Верзии на синџирот на алатки

| Алатка | Верзија |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Четири, чекор по чекор во пракса

### Чекор 1: прво да тргне

По инсталирањето на зависностите, извршете `./test.js` и потврдете дека MoonBit, Bun и `workerd` на локалната машина соработуваат нормално:

```sh
bun install
./test.js
```

По успешен тест, излезот е следен:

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

Ако сакате рачно да испратите барања до рутите, извршете `./dev.js` за да го стартувате локалниот сервис. Скриптот истовремено слуша на `127.0.0.1:8787`（HTTP）и `127.0.0.1:19999`（TCP echo）:

```sh
./dev.js
```

Потоа можете да ја проверите интерфејсот со `curl`:

```sh
# Состојба на runtime, извезени функции и поддршка за JSPI
curl http://127.0.0.1:8787/

# Преминување кинески параметри, враќање поздравна низа
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Анализа на низа што меша ASCII, кинески и Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Повратно испраќање повеќeredен текст преку POST
curl -X POST --data-binary 'line1
Здраво 👋' http://127.0.0.1:8787/echo

# Асинхронo барање до горното одложено API преку JSPI
curl 'http://127.0.0.1:8787/fetch'

# Барање до локалниот TCP echo сервис на портата 19999 преку JSPI и connect()
curl 'http://127.0.0.1:8787/tcp'

# Испраќање изворно HTTP/1.0 барање до example.com:80 преку TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Кодот од репозиторијото е деплоиран и на <https://mooncf-app.5kk.workers.dev/>; заменете го `http://127.0.0.1:8787` во горенаведените команди со онлајн-адресата за директен пристап（ограничувањата на онлајн TCP се опишани во чекор 4）.

### Чекор 2: нула копирање на низи（JS String Builtins）

Без JS String Builtins, размената на низи меѓу JS и Wasm бара кодирање, декодира

Коренот пакет-конфигурациски фајл `src/moon.pkg` е следен:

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

`foreign_library` означува дека коренот пакет се компајлира како библиотека-модул за повикање од гостинот. Подпакетите `src/text/moon.pkg`, `src/fetch/moon.pkg` и `src/tcp/moon.pkg` се декларирани како `pkgtype(kind: "library")`, со исти опции за `wasm-gc` линкување.

`src/app.mbt` користи `#export_name(...)` за извоз на влезната функција, а `src/text/text.mbt` директно ги користи стандардните стринг-методи:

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

При внесување на `"Hello 世界 👋"`, `/analyze` вратува `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Емоджието `👋` зазема 2 UTF-16 кодни единици, па `length()` е `11`, а `char_length()` што брои по Unicode кодни точки е `10`, и `rev()` нема да ги расцепи сурогатните парови.

На гостинската страна мора да се вклучи компатибилносна флаг во `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ако таа флаг недостасува, `workerd` ќе го третира `wasm:js-string` како обичен import-баране, што доведува до неуспешна инстанцирација.

Со парсирање на `_build/mooncf.wasm` преку `lib/wasm.js` се гледат сите статички imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 стринг-константи global
```

При пристап кон `GET /` за време на `workerd` извршување, `WebAssembly.Module.imports()` враќа само `env`, бидејќи builtins и стринг-константите веќе се доставени директно од embedder-от.

### Чекор 3: асинхрони `fetch` (JSPI)

`moonbitlang/core/async` моментално нема `wasm-gc` имплементација на настан-циклус, директно повикање на `@async.sleep` дава `sleep() is unimplemented on WASM backend`. Овој проект користи JSPI за асинхрон I/O: MoonBit страната останува со синхрон начин на пишување функции, за време на чекање V8 го суспендира и го вратува Wasm повик-стекот.

Прво во `src/fetch/fetch.mbt` декларирајте ја хостската импорт-функција `env.fetch` со синхрон потпис:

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

Потоа во `src/worker/wasm.js` изработете JSPI пакување на двете страни: асинхроните импорти се пакуваат со `WebAssembly.Suspending`, а асинхроните влезни точки се извезуваат со `WebAssembly.promising` како функција што враќа `Promise`:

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

За да се потврди процесот на обеснување и враќање,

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

При барање на `/fetch?path=/delay?ms=300&text=...`, V8 преку `fetchSummary` влегува во Wasm; кога повикувањето на `host_fetch` ќе погоди воведувањето `Suspending`, тековната рамка на стека се суспендира; по враќањето на одговорот од `upstream.js`, V8 ја возобновува рамката на стека, продолжува со извршување на `summarize` и конечно го исполнува `Promise`.

### Чекор 4: Нативен TCP (`cloudflare:sockets`)

Излезниот TCP го користи истиот JSPI механизам. `src/tcp/tcp.mbt` го декларира воведувањето `host_tcp` и ги сече првите 64 знаци за враќање резиме:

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

`src/worker/tcp.js` го повикува `connect()` од Cloudflare Workers за воспоставување врска и читање-пишување на податоци од текот; горната граница за секое читање е `MAX_BYTES = 65536`, а на крајот сокетот се затвора во `finally`:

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

Во `src/worker/wasm.js` за `tcpExchange` е додаден `try/catch`; при излезок при поврзување кон MoonBit се вратува `"TCP_ERROR: <порака за грешка>"`.

За локално извршување е потребно да му се дозволи на `workerd` пристап до локалниот повратник (loopback) и до мрежата. Со `workerd.capnp` се конфигурира сервисот `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Придонесен `lib/tcp-server.js` слуша на `127.0.0.1:19999`; при прием на податоци се вратува `"echo:" + payload` и врската се затвора. Под локален самостоен `workerd` сите тестови за `/tcp` поминуваат; тековната тест сметка на Cloudflare при извршување на `connect()` вратува `TCP_ERROR: proxy request failed`, па затоа `./dist.js` по подразбирање ја прескача онлајн TCP проверката; може да се принуди со `CF_TEST_TCP=1 ./dist.js`.

### Чекор 5: Оптимизација на големината (`moon-wasm-opt`)

`lib/build.js` по `release` компајлацијата ја повикува алатката `moon-wasm-opt` (Binaryen 125) содржана во MoonBit алатниот синџир за вторична оптимизација:

| Фаза | Големина |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (намалено за 2.2 KB, пад од 35.9%) |
| По Brotli компресија | `1.8 KB` |

К

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Параметрите се делат во три групи според намената:

- `--enable-gc --enable-reference-types --enable-multivalue`: овозможува поддршка за WasmGC, референтни типови и повеќекратни повратни вредности.
- `-O4 --converge`: оптимизација на највисоко ниво со итерирање додека големината не престане да се менува.
- `--strip-debug --strip-producers --strip-target-features`: ги отстранува сегментите со дебаг-информации и не-рунтајм метадата.

Има две категории на pass што не можат да се овозможат: `--gto` / `--remove-unused-types` / `--type-merging` бараат претпоставка за `--closed-world` и би ја нарушиле библиотеката со хост `imports`; `--minify-imports` ги менува имињата на увозите и би ја нарушил конвенцијата за модули и вградени врски во `workerd`.

### Чекор 6: Рутинг, тестирање и објавување

#### HTTP рутинг

| Метод | Патека | Опис |
| --- | --- | --- |
| `GET` | `/` | Информации за рунтајм, wasm exports и JSPI поддршка |
| `GET` | `/hello?name=World` | Стрингот се проследува во MoonBit, се составува поздрав и се враќа |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 должина, број на кодни точки, прв карактер, првите 3 карактери, резултат од инверзирање |
| `POST` | `/echo` | Стрингот од телото на барањето се враќа непроменет (не-POST враќа `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit преку JSPI повикува горен `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit преку JSPI повикува `cloudflare:sockets` |
| Друго | Други патеки | Враќа `404` `{ error: "not_found" }` |

#### Автоматизирано тестирање и објавување

`./test.js` последователно ги извршува трите проверки: градење и потврдување на намалена големина, статичка проверка на 5-те exports на `wasm:js-string` и константите `wasm:js/string-constants`, кревање на `workerd` и локална TCP echo услуга за извршување на сите HTTP/JSPI/TCP случаи во `lib/cases.js`.

Деплоирањето во продукција се извршува преку директно повикување на Cloudflare Workers REST API v4 од `./dist.js` и `lib/cloudflare.js`, без потреба од инсталирање на `wrangler`. Пред деплоирање, експортирајте `CF_ID` и `CF_TOKEN` во `~/.config/token/cf.js` (или преку патека зададена со `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token со дозволи за уредување на Workers";
```

По извршувањето на `./dist.js`, скриптата повторно ќе го компајлира и оптимизира `.wasm`, ќе ги отпреми `mooncf-upstream` и `mooncf-app`, ќе го поврзе со `UPSTREAM`, ќе ги овозможи `workers.dev` поддомените за двете, а потоа ќе ја изврши `onlineCases` проверката на онлајн-адресите.

#### Најчесто користени команди

| Команда | Опис |
| --- | --- |
| `bun install` | Инсталира ги зависностите (вклучувајќи `workerd`) |
| `./build.js` | Гради, оптимизира и ги прикажува `.wasm`-фајловите и Brotli-димензиите |
| `./test.js` | Ги извршува градењето, статичките imports и локалните интеграциони тестови |
| `./dev.js` | Покрева локален `workerd` (`127.0.0.1:8787`) и TCP echo-сервис (`127.0.0.1:19999`) |
| `./dist.js` | Објавува на Cloudflare и ги извршува онлајн-проверките |
| `CF_TEST_TCP=1 ./dist.js` | Објавува и принудно ги извршува онлајн TCP-проверките |

## Пет, план за следниот чекор

Тековниот проект веќе го потврди начинот на соработка меѓу `wasm-gc`, JS String Builtins, JSPI и `cloudflare:sockets`. Понатаму се планира врз оваа основа да се прошират можностите во независни клиентски библиотеки за PostgreSQL и Redis:

1. **Слој за пренос на бајт-текови (`mooncf/socket`)**: Тековното еднократно текстовно барање ќе се преобрази во мост за читање и пишување преку двојно-бајтски текови (`Bytes` / `Uint8Array`) со долготрајна врска, со поддршка за `secureTransport: "off" | "on" | "starttls"`, надградба преку `socket.startTls()` и обработка на истекување на времето.
2. **Redis клиент (`mooncf/redis`)**: Имплементиран со чист MoonBit — RESP2 / RESP3 стриминг парсирање и кодирање, поддршка за `AUTH` / `HELLO`, зачувени KV/Hash/List/ZSet команди, Pipeline и `MULTI` / `EXEC`.
3. **PostgreSQL клиент (`mooncf/pg`)**: Имплементиран со чист MoonBit — Wire Protocol v3, вклучувајќи `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 автентификација, параметризирани Simple/Extended Query, трансакции и декодирање на зачувени типови.

## Шест, Референци

- [Официјален блог на MoonBit: Објаснување за поддршка на JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Официјална документација на MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Репозиторија на WebAssembly GC предлог](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins предлог](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) предлог](https://github.com/WebAssembly/js-promise-integration)
- [V8 официјален блог: Воведување на WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd отворен код репозиторија](https://github.com/cloudflare/workerd)
- [Cloudflare Workers документација: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers документација: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Онлајн демо на mooncf](https://mooncf-app.5kk.workers.dev/)
