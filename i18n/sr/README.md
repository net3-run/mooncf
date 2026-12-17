# mooncf

Минимални практични пројекат са MoonBit `wasm-gc` и независним `workerd`. Тренутно су успостављени HTTP маршрути, нулто копирање стрингова преко JS String Builtins, асинхрони `fetch` преко JSPI и TCP везе преко `cloudflare:sockets`. Оптимизована `.wasm` датотека има 4.0 KB (1.8 KB након Brotli компресије).

На основу ове основе, следећи корак пројекта биће да се на Cloudflare `connect()` изграде изворне библиотеке за везу са PostgreSQL-ом (Wire Protocol v3) и Redis-ом (RESP2 / RESP3), намењене за MoonBit `wasm-gc`.

## 1. Позадина

Cloudflare Workers и његов отворени рунтајм `workerd` раде на V8 Isolates-има и имају строга ограничења на величину пакета скрипти и време хладног покретања. У таквом окружењу увођење језика који није JavaScript раније је углавном запирало на три проблема:

- **Величина рунтајма**: Језици са прикупљањем смећа (нпр. Go) обично морају да уграде и рунтајм и GC у `.wasm`, па величина често достиже неколико MB; Rust је мањи, али у пословној логици захтева управљање власништвом и лепак са `wasm-bindgen`.
- **Трошкови кодирања/декодирања стрингова**: Традиционални Wasm нема изворни тип стринга, па се при сваком преносу стринга између JS-а и Wasm-а морају обавити UTF-8 / UTF-16 трансформације и копирање меморије у линеарној меморији.
- **Адаптација асинхроног у/из**: Ивична логика у великој мери зависи од `fetch`-а и мрежних веза. Традиционални синхрони Wasm не може директно да чека JS `Promise`, а увођење Asyncify инструмената поново увећава величину производа.

MoonBit заједно са три карактеристике WebAssembly-а истовремено решава све три врсте проблема:

- **WasmGC**: Распоред објеката и прикупљање смећа препуштају се директно домаћем V8 мотору, па није потребно спаковати рунтајм у `.wasm`.
- **JS String Builtins**: Преко `wasm:js-string` и `wasm:js/string-constants`, MoonBit `String` се директно повезује са JS стринг објектима у V8-у, што омогућава пренос аргумента и повратне вредности без копирања.
- **JSPI (JavaScript Promise Integration)**: Преко `WebAssembly.Suspending` и `WebAssembly.promising`, V8 паузира и обнавља Wasm стек позива, омогућавајући MoonBit-у да обичним синхроним кодом позива асинхроне API-је домаћина.

Раније верзије `workerd` при учитавању статичких `.wasm` модула нису преносиле компилаторске опције потребне за JS String Builtins, због чега се инстанцирање модула са `wasm:js-string` није успело. Нова верзија `workerd` (верзија проверена у овом тексту: `workerd@1.20261216.1` / V8 `16.0.141.12`) додала је ознаку компатибилности `wasm_esm_integration_builtins` и истовремено пружа изворну подршку за JSPI, па се ова комбинација може у потпуности покренути и локално и у продукцији.

## 2. Циљеви

1. Обезбедити минимални шаблон пројекта MoonBit `wasm-gc` + `workerd` који се може директно разложити и поново искористити.
2. Проверити нулто копирање при комуникацији помоћу `JS String Builtins` за ASCII, кинеске знакове и Emoji-е који се представљају помоћу сурогатних парова.
3. Проверити асинхрону везу преко JSPI-ја са `fetch`-ом и излазним TCP везама преко `cloudflare:sockets`.
4. Навести параметре за смањење величине помоћу `moon-wasm-opt`, локалне аутоматизоване тестове и скрипте за објављивање преко Cloudflare API-ја, како би се поставили темељи за накнадно прављење библиотека за везу са PostgreSQL-ом и Redis-ом.

## 3. Структура и алатни ланац

### Односи позива

```mermaid
flowchart TD
    Client["HTTP клијент (curl / прегледач)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP маршрути"]
        WasmJS["src/worker/wasm.js — JSPI обавијање (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"позив извезене функције"| WasmJS
        WasmJS <-->|"String без копирања (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI паузирање/обнављање)"| Upstream
        Wasm -.->|"env.tcp (JSPI паузирање/обнављање)"| TcpJS
    end

    TcpJS -->|"connect() излазни TCP"| TcpSrv["TCP сервис (127.0.0.1:19999 / јавна мрежа)"]
```

`index.js` је задужен за прихватање захтева и расподелу маршрута, док `wasm.js` инстанцира `.wasm` и преко JSPI-ја повезује асинхроне могућности. Обрада стрингова и склапање резултата обављају се у `_build/mooncf.wasm`.

### Списак директоријума

**MoonBit изворни код (`src/`)**

- `src/moon.pkg`: Конфигурација коренског пакета, са декларацијом типа `foreign_library` и опцијама за повезивање са `wasm-gc`
- `src/app.mbt`: Извози `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` и `moon.pkg`, за спајање стрингова и анализу Unicode-а
- `src/fetch/`: `fetch.mbt` и `moon.pkg`, за увоз `env.fetch` и враћање сажетка одговора
- `src/tcp/`：`tcp.mbt` и `moon.pkg`, увоз `env.tcp` и враћање сажетка TCP одговора

**Ниво хоста радника（`src/worker/`）**

- `src/worker/index.js`：улазна тачка `workerd` и HTTP рутирање
- `src/worker/wasm.js`：инстанцирање Wasm-а и обавијавање `fetch` / `tcp` помоћу JSPI-ја
- `src/worker/tcp.js`：реализација читања и писања за `connect()` из `cloudflare:sockets`
- `src/worker/upstream.js`：радни програм горњег тока са кашњењем помоћу `scheduler.wait()`

**Конфигурација и скрипте（коренски директоријум и `lib/`）**

- `workerd.capnp`：локална независна конфигурација `workerd`
- `moon.mod`, `package.json`：MoonBit модули и списак зависности за Bun
- `build.js` / `lib/build.js`：компилирање MoonBit-а, компресија помоћу `moon-wasm-opt` и статистика величине Brotli-ја
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：провера статичких увоза и интеграциони тестови за `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：покретање локалног `workerd` и TCP echo сервиса
- `dist.js` / `lib/cloudflare.js`：отпремање радног програма преко Cloudflare API-ја и онлајн верификација

### Верзије алатног ланца

| Алат | Верзија |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## IV. Корак по корак

### Корак 1: Прво покрените све

Након инсталирања зависности покрените `./test.js` и уверите се да MoonBit, Bun и `workerd` на вашем рачунару раде у складу:

```sh
bun install
./test.js
```

Ако тест прође, приказује се следеће:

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

Ако желите ручно да пошаљете захтев на сваку руту, покрените `./dev.js` за покретање локалног сервиса. Ова скрипта истовремено слуша на `127.0.0.1:8787`（HTTP）и `127.0.0.1:19999`（TCP echo）:

```sh
./dev.js
```

Затим можете да проверите интерфејс помоћу `curl`:

```sh
# Стање времена извршавања, извезених функција и подршке за JSPI
curl http://127.0.0.1:8787/

# Пренос кинеског параметра и враћање поздравне ниске
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Анализа ниске која меша ASCII, кинеске знакове и Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Повратни пут више редова текста преко POST-а
curl -X POST --data-binary 'line1
Здраво 👋' http://127.0.0.1:8787/echo

# Асинхрони захтев преко JSPI-ја до горњег тока са кашњењем
curl 'http://127.0.0.1:8787/fetch'

# Захтев преко JSPI-ја и connect() до локалног TCP echo сервиса на порту 19999
curl 'http://127.0.0.1:8787/tcp'

# Слање изворног HTTP/1.0 захтева преко TCP-а на example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Код из репозиторијума такође је депонован на <https://mooncf-app.5kk.workers.dev/>; замените `http://127.0.0.1:8787` у наведеним командама онлајн адресом и можете директно да приступите сервису（ограничења онлајн TCP-а погледајте у кораку 4）.

### Корак 2: Нула копирања ниски（JS String Builtins）

Без JS String Builtins-а, размена ниски између JS-а и Wasm-а захтева кодирање, конверзију и копирање кроз линеарну меморију. Након укључивања ове функције, MoonBit `String` директно одговара референци на нативну JS ниску у V8-у, па се при преносу параметара, враћању вредности и спајању ниски више не копира линеарна меморија.

Конфигурациони датотека коренског пакета `src/moon.pkg` изгледа овако:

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

`foreign_library` означава да се коренски пакет компилира у библиотечки модуљ који хост може да позива. Подпакети `src/text/moon.pkg`, `src/fetch/moon.pkg` и `src/tcp/moon.pkg` дефинисани су као `pkgtype(kind: "library")` и конфигурисани са истим опцијама повезивања `wasm-gc`.

`src/app.mbt` користи `#export_name(...)` за извоз улазне функције, док `src/text/text.mbt` директно користи стандардне методе за рад са нискама:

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

Када се пошаље `"Hello 世界 👋"`, `/analyze` враћа `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` заузима 2 UTF-16 кодна јединица, па је `length()` једнако `11`, док је `char_length()`, која броји Unicode кодне тачке, једнако `10`; `rev()` такође неће поделити проксни пар.

На страни хоста мора се укључити ознака компатибилности у `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ако та ознака недостаје, `workerd` ће `wasm:js-string` сматрати обичним увозом и покушати да га пронађе, што ће довести до неуспеха инстанцирања.

Анализирајући `_build/mooncf.wasm` помоћу `lib/wasm.js`, могу се видети сви статички увози:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 глобалних константи ниски
```

Међутим, при приступању `GET /` током рада `workerd`, `WebAssembly.Module.imports()` враћа само `env`, јер су builtins и константе ниски директно обезбеђене од стране embedder-а.

### Корак 3: Асинхрони `fetch`（JSPI）

`moonbitlang/core/async` тренутно нема реализацију циклуса догађаја засновану на `wasm-gc`, па директан позив `@async.sleep` доноси грешку `sleep() is unimplemented on WASM backend`. Овај пројекат користи JSPI за приступ асинхроном улазу/излазу: на страни MoonBit-а код и даље користи синхроне функције, док V8 током чекања паузира и обнавља Wasm стек позива.

Прво у `src/fetch/fetch.mbt` прогласите хост-уводну функцију `env.fetch` са синхроним потписом:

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

Затим у `src/worker/wasm.js` на обема странама припремите JSPI обавијаче: асинхрона увоза обавијте са `WebAssembly.Suspending`, а асинхрону улазну тачку изведите са `WebAssembly.promising` као функцију која враћа `Promise`:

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

Да бисте проверили процес паузирања и обнављања, `src/worker/upstream.js` користи `await scheduler.wait(ms)` за стварање стварног асинхроног кашњења:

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

При захтеву `/fetch?path=/delay?ms=300&text=...`, V8 преко `fetchSummary` улази у Wasm; позив `host_fetch` који погоди `Suspending` увоз паузира текући оквир стека; када `upstream.js` врати одговор, V8 обнавља оквир стека, наставља извршавање `summarize` и на крају испуњава `Promise`.

### Корак 4: Нативни TCP (`cloudflare:sockets`)

Излазни TCP поново користи исти JSPI механизам. `src/tcp/tcp.mbt` проглашава `host_tcp` увоз и враћа сажетак првих 64 знака:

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

`src/worker/tcp.js` позива `connect()` из Cloudflare Workers-а да успостави везу и чита/пише податке у токовима; максимална величина једног читања је `MAX_BYTES = 65536`, а веза се затвара у блоку `finally` на крају:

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

`src/worker/wasm.js` обавија `tcpExchange` у `try/catch`; при грешци везе враћа MoonBit-у `"TCP_ERROR: <порука о грешци>"`.

Za lokalno pokretanje potrebno je dozvoliti `workerd` pristup lokalnom loopback-u i mreži. `workerd.capnp` definiše `internet` servis:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Prateći `lib/tcp-server.js` sluša na `127.0.0.1:19999`, nakon primanja podataka vraća `"echo:" + payload` i zatvara vezu. Pod lokalnim, zasebnim `workerd`-om svi `/tcp` testovi prolažu; trenutni testni nalog u Cloudflare produkcijskom okruženju vrati `TCP_ERROR: proxy request failed` pri pozivu `connect()`, zato `./dist.js` po defaultu preskače online TCP validaciju — može se forsirati pokretanjem `CF_TEST_TCP=1 ./dist.js`.

### Korak 5: Optimizacija veličine (`moon-wasm-opt`)

`lib/build.js` nakon `release` kompilacije poziva `moon-wasm-opt` (Binaryen 125) iz MoonBit alatnog lanca radi sekundarne optimizacije:

| Faza | Veličina |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (manje za 2.2 KB, smanjenje 35.9%) |
| Nakon Brotli kompresije | `1.8 KB` |

Komande koje se koriste:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametri su podeljeni u tri grupe po funkciji:

- `--enable-gc --enable-reference-types --enable-multivalue`: omogućava WasmGC, reference tipove i više povratnih vrednosti.
- `-O4 --converge`: najviši nivo optimizacije sa iteracijama dok se veličina više ne menja.
- `--strip-debug --strip-producers --strip-target-features`: uklanja debug informacije i segmente metadata koje nisu runtime.

Dve vrste pass-ova ne mogu se uključiti: `--gto` / `--remove-unused-types` / `--type-merging` zahtevaju `--closed-world` pretpostavku i slomili bi bibliotekarske module sa host `imports`; `--minify-imports` menja imena importa i slomila bi `workerd` konvencije za module i built-in bindinge.

### Korak 6: Rute, testovi i objavljivanje

#### HTTP rute

| Metoda | Putanja | Opis |
| --- | --- | --- |
| `GET` | `/` | Informacije o runtime-u, wasm exportovima i JSPI podršci |
| `GET` | `/hello?name=World` | Niz se prosleđuje u MoonBit, koji gradi pozdrav i vraća ga |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 dužina, broj kodnih tačaka, prvi karakter, prvih 3 karaktera, rezultat obrtanja |
| `POST` | `/echo` | Niz iz tela zahteva se vraća nepromenjen (ne POST vraća `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit preko JSPI poziva upstream `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit preko JSPI poziva `cloudflare:sockets` |
| Ostalo | Ostale putanje | Vraća `404` `{ error: "not_found" }` |

#### Automatsko testiranje i objavljivanje

`./test.js` završava tri koraka verifikacije: build i provera smanjenja veličine, statička provera 5 exportova iz `wasm:js-string` i konstanti iz `wasm:js/string-constants`, pokretanje `workerd`-a i lokalnog TCP echo servisa te izvođenje svih HTTP/JSPI/TCP caseova iz `lib/cases.js`.

Produkcijski deploy obavljaju `./dist.js` i `lib/cloudflare.js` direktnim pozivom Cloudflare Workers REST API v4, bez potrebe za instaliranjem `wrangler`. Pre deploy-a izvezite `CF_ID` i `CF_TOKEN` u `~/.config/token/cf.js` (ili putem putanje navedene preko `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API token sa dozvolama za uređivanje Workersa";
```

После извршавања `./dist.js`, скрипта ће поново компилирати и оптимизовати `.wasm`, отпремити `mooncf-upstream` и `mooncf-app`, повезати `UPSTREAM`, укључити поддомене `workers.dev` за оба, па извршити `onlineCases` валидацију на онлајн адресама.

#### Уобичајене команде

| Команда | Опис |
| --- | --- |
| `bun install` | Инсталира зависности (укључујући `workerd`) |
| `./build.js` | Гради, оптимизује и исписује `.wasm` и величину у Brotli формату |
| `./test.js` | Покреће градење, статичке imports и локалне интеграционе тестове |
| `./dev.js` | Покреће локални `workerd` (`127.0.0.1:8787`) и TCP echo сервис (`127.0.0.1:19999`) |
| `./dist.js` | Објављује на Cloudflare и покреће онлајн валидацију |
| `CF_TEST_TCP=1 ./dist.js` | Објављује и принудно покреће онлајн TCP валидацију |

## Пет, даљих кораци

Тренутни пројекат је већ потврдио начин сарадње `wasm-gc`, JS String Builtins, JSPI и `cloudflare:sockets`. У наредном периоду планира се проширење могућности у засебне клијентске библиотеке за PostgreSQL и Redis:

1. **Слој за пренос бајтног тока (`mooncf/socket`)**: Претворити тренутни једнократни текстуални захтев у мост за читање/писање бинарног бајтног тока (`Bytes` / `Uint8Array`) преко дуготрајне везе, уз подршку за `secureTransport: "off" | "on" | "starttls"`, надоградњу `socket.startTls()` и обраду истекла времена.
2. **Redis клијент (`mooncf/redis`)**: У чистом MoonBit-у имплементирати стриминг парсирање и кодовање RESP2 / RESP3, уз подршку за `AUTH` / `HELLO`, уобичајене KV/Hash/List/ZSet команде, Pipeline и `MULTI` / `EXEC`.
3. **PostgreSQL клијент (`mooncf/pg`)**: У чистом MoonBit-у имплементирати Wire Protocol v3, укључујући `SSLRequest`, `StartupMessage`, аутентификацију Cleartext / MD5 / SCRAM-SHA-256, параметризоване упите Simple/Extended Query, трансакције и декодовање уобичајених типова.

## Шест, референтни материјали

- [Званични MoonBit блог: Објашњење подршке за JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Званична документација MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Репозиторијум предлога WebAssembly GC](https://github.com/WebAssembly/gc)
- [Предлог WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Предлог WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Званични V8 блог: Представљање WebAssembly JSPI API-ја](https://v8.dev/blog/jspi)
- [Отворени репозиторијум Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Документација Cloudflare Workers: TCP сокови (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Документација Cloudflare Workers: Заставице компатибилности](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Онлајн демонстрациони адреса mooncf](https://mooncf-app.5kk.workers.dev/)
