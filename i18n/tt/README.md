# mooncf

MoonBit `wasm-gc` һәм аерым `workerd` өчен минималь практикалык проект. Хәзерге вакытта HTTP юллары, JS String Builtins нуль-копияләнүче тамгалар, JSPI асинхрон `fetch` һәм `cloudflare:sockets` TCP бәйләнешләре эшли, оптимизацияләнгән `.wasm` зурлыгы 4.0 KB (Brotli кысылгачтан соң 1.8 KB).

Бу нигез өстендә, проектның киләсе адымы Cloudflare `connect()` аша MoonBit `wasm-gc` өчен PostgreSQL (Wire Protocol v3) һәм Redis (RESP2 / RESP3) тәбыйии бәйләнеш китапларын ясау булыр.

## I. Фөндәмә

Cloudflare Workers һәм аның ачык чыганаклы рәвештәге `workerd` V8 Isolates өстендә эшли, скрипт пакетларының зурлыгына һәм салкын йөкләнү вакытына каты чикләмәләр куела. Мондый тирә-мохитта JavaScript булмаган телләрне кертү тарихи яктан өч мәсьәләдә тоткарланып килгән:

- **Рәвештәге зурлыгы**: чүп җыюлы телләр (мәсәлән, Go) гадәттә рәвештәге һәм GC-.ны бергә `.wasm` куйып бикәргә җыяларлар, зурлык гадәттә берничә MB ка җитә; Rust зурлыгы кечерәк, ләкин эш логикасында игъбар итеп тоту һәм `wasm-bindgen` ябыштыргыч эшләнә ала.
- **Тамгаларны кодлау/декодлау артык чыгым**: традицион Wasm-да тәбыйии тамга тырышы юк, JS һәм Wasm арасында һәр тамга тапшыру өчен сызыклы хәтердә UTF-8 / UTF-16 әверелеп китү һәм хәтер күчереп җибәрү кирәк.
- **Асинхрон I/O яраштыру**: чик логикасы күпкә `fetch` һәм челтәр бәйләнешләренә таяна, традицион синхрон Wasm JS `Promise`-не турыдан-туры көтеп бирә алмый, Asyncify урынына инкрументация китерү нәтиҗәләр зурлыгын киңәйтә.

MoonBit һәм өч WebAssembly үзчәлеге бу өч төр мәсьәләне берьюл хәллә:

- **WasmGC**: объект җайлаштыру һәм чүп җыю турыдан-туры ия V8 движок яуап тора, `.wasm` эченә рәвештәге куйу кирәк түгел.
- **JS String Builtins**: `wasm:js-string` һәм `wasm:js/string-constants` аша MoonBit `String` турыдан-туры V8-дәге JS тамга объектларына туры килә, нуль-копияләнүче параметр тапшыру һәм кире кайту мөмкин була.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` һәм `WebAssembly.promising` аша V8 Wasm чакыру җыелмасын туар һәм яңартып итә, MoonBit ия асинхрон API-ларын гади синхрон язылда чакырырга мөмкин.

Башлангыч `workerd` статик `.wasm` модулларын йөкләгәндә JS String Builtins өчен кирәк булган компиляция опцияләрен бирми, шуңа `wasm:js-string` белән модулларны оештыру үзәк булмый. Яңа `workerd` (бу мәкаләдә тикшерелгән версия `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` тыңлашыз белемнән өстәлгән һәм JSPI-ны тәбыйии бирә, шул аркада бу комбинация җирле һәм онлайн пәйда итеп эшли ала.

## II. Максатлар

1. Турыдан-туры таратып җибәрү һәм кабатларга мөмкин булган MoonBit `wasm-gc` + `workerd` минималь проект Үзрәген бирү.
2. `JS String Builtins`-ның ASCII, кытай һәм Emoji агент парлары өчен нуль-копияләнүче үзара эшләүен тикшерү.
3. JSPI аша асинхрон `fetch` һәм `cloudflare:sockets` сырткы TCP бәйләнешләрен юллауны тикшерү.
4. `moon-wasm-opt` зурлык кыстыру параметрләрен, җирле автоматик тестлау һәм Cloudflare API чыгару скриптларын бирү, киләчәктә PostgreSQL / Redis бәйләнеш китапларын эчәртү өчен нигез салу.

## III. Төзелеш һәм корал чылбыры

### Чакыру бәйләнешләре

```mermaid
flowchart TD
    Client["HTTP Client (curl / браузер)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP юллары"]
        WasmJS["src/worker/wasm.js — JSPI якынмасы (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"экспорт функцияләрен чакыру"| WasmJS
        WasmJS <-->|"нуль-копияләнүче String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI туар/яңарту)"| Upstream
        Wasm -.->|"env.tcp (JSPI туар/яңарту)"| TcpJS
    end

    TcpJS -->|"connect() сырткы TCP"| TcpSrv["TCP хезмәте (127.0.0.1:19999 / җәмгыять челтәре)"]
```

`index.js` гарәпнәрне кабул итү һәм юлларны бүлү өчен җавап бирә, `wasm.js` `.wasm`-ны оештыру һәм JSPI аша асинхрон сәләтләрне урамлау өчен җавап бирә, тамгаларны эшкәртү һәм нәтиҗәләрне җыю `_build/mooncf.wasm` эчендә башкарыла.

### Каталог исемлеге

**MoonBit чыганак кодлары (`src/`)**

- `src/moon.pkg`: тамга пакет тәэминнәме, `foreign_library` тырышын һәм `wasm-gc` линковка опцияләрен белдерә
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` экспорт итә
- `src/text/`: `text.mbt` һәм `moon.pkg`, тамгаларны тоту һәм Unicode анализ
- `src/fetch/`: `fetch.mbt` һәм `moon.pkg`, `env.fetch` киртәләр һәм җавап хуласын кире кайтара
- `src/tcp/`：`tcp.mbt` һәм `moon.pkg`, `env.tcp` импортлап, TCP җавабының йомгаклавын кайтара

**Worker хост катламы（`src/worker/`）**

- `src/worker/index.js`：`workerd` керү ноктасы һәм HTTP маршрутизациясе
- `src/worker/wasm.js`：wasm инстанциацияли, JSPI ярдәмендә `fetch` / `tcp` урала
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` уку-язу реализациясе
- `src/worker/upstream.js`：`scheduler.wait()` тоткарлавы белән өске агым Worker

**Конфигурацияләр һәм скриптлар（төп каталог һәм `lib/`）**

- `workerd.capnp`：локаль мөстәкыйль `workerd` конфигурациясе
- `moon.mod`, `package.json`：MoonBit модульләре һәм Bun бәйлелекләре исемлеге
- `build.js` / `lib/build.js`：MoonBit компиляциясе, `moon-wasm-opt` кысылтуы һәм Brotli күләме исәпләү
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：статик imports тикшерүе һәм `workerd` интеграция тестлары
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：локаль `workerd` һәм TCP echo сервисын башлау
- `dist.js` / `lib/cloudflare.js`：Cloudflare API аша Worker йөкләп, онлайн тикшерү үткәрү

### Кораллар чылбыры версияләре

| Корал | Версия |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## IV. Адым саен гамәлгә

### 1 нче адым: башта эшләтеп карыйк

Бәйлелекләрне урнаштырганнан соң `./test.js` эшләтеп, җайланмада MoonBit, Bun һәм `workerd` бергә нормаль эшләвен тикшерегез:

```sh
bun install
./test.js
```

Тест уңышлы үтсә, түбәндәгечә чыгарыла:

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

Әгәр һәр маршрутны кулдан сорарга кирәк булса, `./dev.js` эшләтеп локаль сервисны башлатыгыз. Бу скрипт берьюлы `127.0.0.1:8787`（HTTP）һәм `127.0.0.1:19999`（TCP echo）портларын тыңлый:

```sh
./dev.js
```

Аннары `curl` ярдәмендә интерфейсларны тикшерергә мөмкин:

```sh
# Эш вакыты, экспортланган функцияләр һәм JSPI ярдәме торышы
curl http://127.0.0.1:8787/

# Кытайча параметр кертелгәч, сәламләү җөмләсе кайтарыла
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, кытай язуы һәм Emoji символлары кушылган җөмләне анализлау
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST аша берничә юллы текстны җибәреп кайтару
curl -X POST --data-binary 'line1
Сәлам 👋' http://127.0.0.1:8787/echo

# JSPI аша өске агымдагы тоткарланган интерфейскә асинхрон сорау
curl 'http://127.0.0.1:8787/fetch'

# JSPI һәм connect() аша локаль 19999 портындагы TCP echo сервисына сорау
curl 'http://127.0.0.1:8787/tcp'

# TCP аша example.com:80 адресына башлангыч HTTP/1.0 соравын җибәрү
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Репо коды да <https://mooncf-app.5kk.workers.dev/> адресына урнаштырылды; югарыдагы командадагы `http://127.0.0.1:8787` адресын онлайн адреска алыштырсагыз, турыдан-туры кереп була (онлайн TCP чикләүләре турында 4 нче адымда карагыз).

### 2 нче адым: юлларны нуль күчерү (JS String Builtins)

JS String Builtins булмаганда, JS белән Wasm арасында юллар алмашканда сызыкча хәтер аша кодлау-кодтан чыгару һәм күчерү башкарырга туры килә. Бу үзенчәлекне кабызгач, MoonBit-ның `String` тибы турыдан-туры V8-ның туган JS юлларына сылтамаларга туры килә, шуңа күрә функцияләргә параметрлар тапшыру, кайтару һәм юлларны берләштерү вакытында сызыкча хәтердә күчерү башкарылмый.

Төп пакет конфигурациясе `src/moon.pkg` түбәндәгечә:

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

`foreign_library` төп пакетның хост тарафыннан чакырыла торган китап модуленә компиляцияләнүен белдерә. Аскы пакетлар `src/text/moon.pkg`, `src/fetch/moon.pkg` һәм `src/tcp/moon.pkg` `pkgtype(kind: "library")` итеп игълан ителгән һәм бер үк `wasm-gc` бәйләү параметрлары белән көйләнгән.

`src/app.mbt` `#export_name(...)` ярдәмендә кереш функциясен экспортлый, ә `src/text/text.mbt` стандарт юл методларын турыдан-туры куллана:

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

`"Hello 世界 👋"` керткәндә, `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` кайтара. `👋` эмодзи 2 UTF-16 код берәмлеген били, шуңа күрә `length()` — `11`, ә Unicode код нокталары буенча саналган `char_length()` — `10`. `rev()` да прокси-җөпне бозмый.

Хост ягында `workerd.capnp` файлында ярашлылык билгесен ачырга кирәк:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Бу билге булмаса, `workerd` `wasm:js-string`-не гади import итеп эзли, нәтиҗәдә инстансация уңышсыз тәмамлана.

`lib/wasm.js` ярдәмендә `_build/mooncf.wasm` файлын анализлагач, барлык статик importларны күргәлисең:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 юл константасы global
```

Ә `workerd` runtime'ында `GET /` мөрәҗәгате чакырганда, `WebAssembly.Module.imports()` бары тик `env` генә кайтара, чөнки builtins һәм битлекләр константалары embedder тарафыннан алдан тәэмин ителә.

### 3-нче адым: асинхрон `fetch` (JSPI)

`moonbitlang/core/async` хәзер `wasm-gc` вакыйгалар циклы реализациясенә ия түгел, шуңа `@async.sleep` турыдан-туры чакырылса `sleep() is unimplemented on WASM backend` хатасы чыга. Бу проект асинхрон I/O өчен JSPI куллана: MoonBit якта синхрон функцияләр язучагы саклана, ә көтү вакытында V8 Wasm чакыру stack'ын тоткарларга һәм торгызырга кирәк.

Башта `src/fetch/fetch.mbt` файлында хост импорт функциясы `env.fetch`-ны синхрон имза буенча белдерергә:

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

Аннары `src/worker/wasm.js` ике ягында да JSPI урамалауны дөрес эшләргә: асинхрон импортларны `WebAssembly.Suspending` белән урамалап, асинхрон керү ноктасын `WebAssembly.promising` аша `Promise` кайтарып бирүче функция итеп чыгарырға:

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

Турып тору һәм тораклашу процессын тикшерү өчен, `src/worker/upstream.js` `await scheduler.wait(ms)` ярдәмендә чын асинхрон кичекергә игезә:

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

`/fetch?path=/delay?ms=300&text=...` соравы булганда, V8 `fetchSummary` аша Wasm-га керә, `host_fetch` чакыруы `Suspending` импортына кагулы булгач, хәзерге стак кадәрен турып тотырга; `upstream.js` җавап кайтканда, V8 стак кадәрен тораклатып `summarize` аша эшләргә дәвам итә һәм ахырда `Promise`-не үти.

### 4 нче адым: төп TCP (`cloudflare:sockets`)

Чыгу TCP шул ук JSPI механизмын җыелып куллана. `src/tcp/tcp.mbt` `host_tcp` импортын белдерә һәм беренче 64 хәрефне алып кыскача җыентык кире кайтара:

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

`src/worker/tcp.js` Cloudflare Workers-ның `connect()`-ын чакырып тоташма урнаштыра һәм агым мәгълүматларын укый-яза, бер укучы чиге `MAX_BYTES = 65536`, ахырында `finally` эчендә сокетны яба:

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

`src/worker/wasm.js` `tcpExchange`-ка `try/catch` өстәгән, тоташма кимчелеге очракта MoonBit-ка `"TCP_ERROR: <хаталык мәгълүматы>"` кайтара.

Өлкәдә эшләү өчен `workerd`-гә өлкәдәге әйләнү һәм торак мөрәҗәгәсен рөхсәт итәргә кирәк. `workerd.capnp` конфигурациясендә `internet` хезмәте көйләнгән:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Яраштыру `lib/tcp-server.js` `127.0.0.1:19999` ишетә, мәгълүмат алгач `"echo:" + payload` кире яза һәм тоташманы яба. Өлкәдә бәйсез `workerd`-та `/tcp` тестлары тулысынча үтә; хәзерге тест аккаунты Cloudflare онлайнда `connect()` чакыруын `TCP_ERROR: proxy request failed` кайтара, шуңа күрә `./dist.js` онлайн TCP тикшерүне юкка чыгара, `CF_TEST_TCP=1 ./dist.js` аша мәҗбүри эшләргә мөмкин.

### 5 нче адым: күләм оптимизациясе (`moon-wasm-opt`)

`lib/build.js` `release` компиляциясеннән соң MoonBit чылбырының үз `moon-wasm-opt` (Binaryen 125) куялганын икенче оптимизация өчен чакыра:

| этап | зурлык |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB кимү, 35.9% түбәнәю) |
| Brotli кысылгач | `1.8 KB` |

Кулланылган командалар түбәндәгечә:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Параметрлар өч төркемгә бүленә:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, референция төрләре һәм мөтәгамма кайтарып бирү ярдәмен ача.
- `-O4 --converge`: иң югары дәрәҗәдәге оптимизация һәм күләм үзгәрмәгәнче итерация.
- `--strip-debug --strip-producers --strip-target-features`: отладка мәгълүматларын һәм чыганагыздан тупланган төс-метасегментларны алып ташлый.

Ике төр пастны кулланып булмый: `--gto` / `--remove-unused-types` / `--type-merging` `--closed-world` фаразларын таләп итә, хост `imports`-ы булган китапханә модульләрен вәхә кыла; `--minify-imports` импорт исләрен үзгәртә, `workerd` модуль һәм кире эшләүчәле бәйләнеш килешүен боза.

### 6 нчы адым: маршрут, тест һәм чыгару

#### HTTP маршруты

| ысул | юл | аңлатылу |
| --- | --- | --- |
| `GET` | `/` | runtime, wasm чыгарулар һәм JSPI ярдәме мәгълүматы |
| `GET` | `/hello?name=World` | Мәтнән MoonBit-ка кереп сәламәшләр җыелгач кире кайтыр |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 озынлыгы, код нокталары саны, беренче хәреф, беренче 3 хәреф, кире юнәлеш нәтиҗәсе |
| `POST` | `/echo` | Сорау теле мәтене кире кайтарырга (POST түгел булса `405` кайтара) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI аша югарырак `UPSTREAM.fetch`-ны чакыра |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI аша `cloudflare:sockets`-ны чакыра |
| башка | башка юллар | `404` `{ error: "not_found" }` кайтара |

#### Автоматизацияләнгән тест һәм чыгару

`./test.js` өч адымлы тикшерүне үтә: төзеп һәм күләм кимүен тикшерү, `wasm:js-string` 5 чыгаруы һәм `wasm:js/string-constants` консталарын статик тикшерү, `workerd` һәм өлкәдәге TCP echo хезмәтен туплап `lib/cases.js`-тагы барлык HTTP/JSPI/TCP очракларын эшләтү.

Онлайн чыгару `./dist.js` һәм `lib/cloudflare.js` аша турыдан-туры Cloudflare Workers REST API v4-не чакырып эшләнә, `wrangler` куу кирәкми. Чыгарудан алдын `~/.config/token/cf.js`-та (яки `CF_CONFIG` юлы белән билгеләнгән файлда) `CF_ID` һәм `CF_TOKEN` килеп чыгар:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers редакцияләү хокукларына ия булган API Token";
```

`./dist.js` тәмамлангач, скрипт `.wasm` файлын яңадан компиляцияләп оптимизацияли, `mooncf-upstream` һәм `mooncf-app` кушылмаларын юклый, `UPSTREAM` ны бәйли, икесенең дә `workers.dev` субдоменын ача, аннары онлайн адресларда `onlineCases` тикшерүен башкара.

#### Еш кулланыла торган буырыклар

| Буырык | Аңлатма |
| --- | --- |
| `bun install` | Бәйләнешләрне урнаштыру (эчендә `workerd`) |
| `./build.js` | Төзү, оптимизацияләү һәм `.wasm` белән Brotli зурлыгын чыгару |
| `./test.js` | Төзелешне, статик импортларны һәм локаль интеграция тестларын эшләтү |
| `./dev.js` | Локаль `workerd` (`127.0.0.1:8787`) һәм TCP echo хезмәтен (`127.0.0.1:19999`) башлау |
| `./dist.js` | Cloudflare'ка чыгару һәм онлайн тикшерү үткәрү |
| `CF_TEST_TCP=1 ./dist.js` | Чыгару һәм онлайн TCP тикшерүен мәҗбүри башкару |

## Биш, Киләсе адымнар планы

Хәзерге проект `wasm-gc`, JS String Builtins, JSPI һәм `cloudflare:sockets` арасындагы хезмәттәшлек ысулын тикшереп раслады. Киләсегә план шуңа нигезләнеп мөмкинлекләрне киңәйтеп бәйсез PostgreSQL һәм Redis клиент китапханәләрен төзү:

1. **Байт агымы тапшыру катламы (`mooncf/socket`)**: Хәзерге бер тапкырлык текст соравын озын тотып торучы икilik байт агымы (`Bytes` / `Uint8Array`) уку-язу күперләмәсенә әверелдерү, `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` яңартуы һәм вакыт тәмамлану эшкәртүен яклау.
2. **Redis клиент (`mooncf/redis`)**: Саф MoonBit белән RESP2 / RESP3 агымча аңлатылу һәм кодлауны гамәлгә ашыру, `AUTH` / `HELLO`, еш кулланыла торган KV/Hash/List/ZSet буырыкларын, Pipeline һәм `MULTI` / `EXEC` ны яклау.
3. **PostgreSQL клиент (`mooncf/pg`)**: Саф MoonBit белән Wire Protocol v3 не гамәлгә ашыру, шул исәптән `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 аутентификация, Simple/Extended Query параметрлаштырылган соравлар, транзакцияләр һәм еш кулланыла торган төрләрне декодлау.

## Алты, Чыганаклар

- [MoonBit рәсми блог: JS String Builtins яклау аңлатмасы](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit рәсми документация](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC проект репозиториясе](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins проект](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) проект](https://github.com/WebAssembly/js-promise-integration)
- [V8 рәсми блог: WebAssembly JSPI API таныштыру](https://v8.dev/blog/jspi)
- [Cloudflare workerd ачык код репозиториясе](https://github.com/cloudflare/workerd)
- [Cloudflare Workers документациясе: TCP Socketлар (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers документациясе: Төзлектәшлек беләүләре](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf онлайн күргәзмә адресы](https://mooncf-app.5kk.workers.dev/)
