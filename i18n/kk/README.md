# mooncf

MoonBit `wasm-gc` және тәуелсіз `workerd` бойынша минималды практикалық жоба. Қазіргі жағдайда HTTP маршруті, JS String Builtins арқылы нөлдік көшірулік жолдар, JSPI асинхронды `fetch` және `cloudflare:sockets` TCP қосылыстары іске қосылды, оптимизациядан кейін `.wasm` көлемі 4.0 KB (Brotli қысылғаннан кейін 1.8 KB).

Осы базалық деңгейге сүйене отырып, жобаның келесі қадамы Cloudflare `connect()` қаптауына негізделген, MoonBit `wasm-gc`-ке арналған PostgreSQL (Wire Protocol v3) және Redis (RESP2 / RESP3) нативті қосылым кітапханаларын жасау болмақ.

## I. Фон

Cloudflare Workers және оның ашық кодты уақыт жұмыс істеу қоры `workerd` V8 İzolatтарда орындалады, сценарий пакеттерінің көлемі мен суық іске қосу уақытына қатаң шектеулер қойылады. Мұндай ортада JavaScript емес тілдерді енгізу бұрын негізінен үш нәрсемен шектелді:

- **Жұмыс істеу қорының көлемі**: Жинақталатын жадты басқару (GC) бар тілдер (мысалы, Go) әдетте runtime мен GC-ді бірге `.wasm`-ге тиеді, көлемі көптеген MB-қа жетеді; Rust көлемі кіші болғанымен, бизнес логикасында меншіктілік пен `wasm-bindgen` жапсырмаларын өңдеу қажет.
- **Жолдарды кодтау/декодтау шығыны**: Дәстүрлі Wasm-де нативті жол түрі жоқ, әрбір JS пен Wasm арасындағы жол алмасуды сызықтық жадта UTF-8 / UTF-16 конвертациясы мен жадты көшіруді талап етеді.
- **Асинхронды I/O бейімдеу**: Шекаралық логика көбіне `fetch` және желі қосылыстарына тәуелді, дәстүрлі синхронды Wasm JS `Promise`-ді тікелей күте алмайды, ал Asyncify інструментациясын қолдану өнім көлемін одан әрі ұлғайтады.

MoonBit және үш WebAssembly қасиеті осы үш мәселені бір мезгілде шешті:

- **WasmGC**: Объектілердің орналасуы мен жинақталатын жадты басқару тікелей қожайын V8 қозғалтқышына тапсырылады, `.wasm` ішінде runtime-ті тиеудің қажеті жоқ.
- **JS String Builtins**: `wasm:js-string` және `wasm:js/string-constants` арқылы MoonBit `String` V8 ішіндегі JS жол объектісіне тікелей сәйкестендіріліп, нөлдік көшірулік параметр беруді және қайтаруды қамтамасыз етеді.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` және `WebAssembly.promising` арқылы V8 Wasm шақыру тосығын ілгертпесіне алып қалып қайта қалпына келтіреді, бұл MoonBit-те қожайынның асинхронды API-сын кәдімгі синхронды жазу стилімен шақыруға мүмкіндік береді.

Ерте кездегі `workerd` статикалық `.wasm` модулін жүктегенде JS String Builtins-ке қажетті құрастыру параметрлерін бермеген, нәтижесінде `wasm:js-string` қамтитын модульдің инициализациясы сәтсіз аяқталды. Жаңа нұсқадағы `workerd` (бұл мақалада тексерілген нұсқа `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` сәйкестік белгісін қосып, сонымен қатар нативті JSPI қолдауын ұсынады, осы комбинация жергілікті және серверде толық жұмыс істеуге мүмкіндік береді.

## II. Мақсаттар

1. Туранда ыдыратып қайта пайдалануға болатын MoonBit `wasm-gc` + `workerd` минималды жоба үлгісін ұсыну.
2. `JS String Builtins`-тің ASCII, қытай тілі және Emoji суррогат жұптары бойынша нөлдік көшірулік өзара байланысын растау.
3. JSPI арқылы асинхронды `fetch` пен `cloudflare:sockets` шығыс TCP қосылысын көпірлеуді растау.
4. `moon-wasm-opt` көлем қысқарту параметрлерін, жергілікті автотесттер мен Cloudflare API арқылы жариялау скриптінің үлгісін беру, кейін PostgreSQL / Redis қосылым кітапханаларын қаптауға негіз қалау.

## III. Құрылым және құралдар тізбегі

### Шақыру қатынастары

```mermaid
flowchart TD
    Client["HTTP Client (curl / браузер)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP маршруті"]
        WasmJS["src/worker/wasm.js — JSPI қаптауы (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"экспортталған функцияларды шақыру"| WasmJS
        WasmJS <-->|"нөлдік көшірулік String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI ілгерту/қалпына келтіру)"| Upstream
        Wasm -.->|"env.tcp (JSPI ілгерту/қалпына келтіру)"| TcpJS
    end

    TcpJS -->|"connect() шығыс TCP"| TcpSrv["TCP қызметі (127.0.0.1:19999 / шығыс желі)"]
```

`index.js` сұрауларды қабылдау мен маршруттарды бөлу үшін жауапты, `wasm.js` `.wasm` модулін инициализациялап асинхронды қабілеттерді JSPI арқылы көпірлеу үшін жауапты, жолдарды өңдеу және нәтижелерді құрастыру `_build/mooncf.wasm` ішінде орындалады.

### Каталог тізімі

**MoonBit дереккөзі (`src/`)**

- `src/moon.pkg`: тамыр пакет конфигурациясы, `foreign_library` түрін және `wasm-gc` байланыс параметрлерін мәлімдейді
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` экспорттайды
- `src/text/`: `text.mbt` және `moon.pkg`, жолдарды қосу және Unicode талдау
- `src/fetch/`: `fetch.mbt` және `moon.pkg`, `env.fetch` импорттайды және жауап қорытындысын қайтарады
- `src/tcp/`：`tcp.mbt` және `moon.pkg`, `env.tcp` модулін импорттап, TCP жауабының қорытындысын қайтарады

**Worker хост қабаты（`src/worker/`）**

- `src/worker/index.js`：`workerd` кіру нүктесі және HTTP жолдары
- `src/worker/wasm.js`：wasm-ты инстанциялап, JSPI арқылы `fetch` / `tcp` функцияларын қаптайды
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` функциясының оқу-жазу іске асырылымы
- `src/worker/upstream.js`：`scheduler.wait()` кідірісімен жоғарғы ағын Worker-ы

**Конфигурациялар мен скрипттер（түпкі каталог пен `lib/`）**

- `workerd.capnp`：жергілікті дербес `workerd` конфигурациясы
- `moon.mod`、`package.json`：MoonBit модульдері мен Bun тәуелділіктерінің тізімі
- `build.js` / `lib/build.js`：MoonBit-ті компиляциялау, `moon-wasm-opt` арқылы сығу және Brotli көлеміне статистика
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：статикалық импорттарды тексеру және `workerd`-мен интеграциялық тест
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：жергілікті `workerd` пен TCP echo қызметін іске қосу
- `dist.js` / `lib/cloudflare.js`：Cloudflare API арқылы Worker-ды жүктеп, онлайн тексеру жүргізу

### Құралдар тізбегінің нұсқалары

| Құрал | Нұсқа |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## IV. Қадам-қадаммен іске асыру

### 1-қадам: алдымен іске қосу

Тәуелділіктерді орнатқаннан кейін `./test.js` скриптіні іске қосып, жергілікті MoonBit, Bun және `workerd`-тің өзара дұрыс жұмыс істейтінін тексеріңіз:

```sh
bun install
./test.js
```

Тест сәтті өтсе, мынадай нәтиже шығады:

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

Әрбір жолды қолмен сұрау үшін `./dev.js` скрипті арқылы жергілікті қызметті іске қосуға болады. Бұл скрипт `127.0.0.1:8787`（HTTP）және `127.0.0.1:19999`（TCP echo）порттарын бір мезгілде тыңдайды:

```sh
./dev.js
```

Содан кейін `curl` арқылы интерфейсті тексеруге болады:

```sh
# Іске қосылу кезіндегі, экспортталған функциялар мен JSPI қолдауының күйі
curl http://127.0.0.1:8787/

# Қытай тіліндегі параметрді жіберіп, сәлемдесу жолын қайтару
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, қытай иероглифтері мен Emoji аралас жолды талдау
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST арқылы бірнеше жолды мәтінді жіберіп, қайтару
curl -X POST --data-binary 'line1
Сәлем 👋' http://127.0.0.1:8787/echo

# JSPI арқылы жоғарғы ағындағы кідірісті интерфейске асинхронды сұрау жіберу
curl 'http://127.0.0.1:8787/fetch'

# JSPI мен connect() арқылы жергілікті 19999 порттағы TCP echo қызметіне сұрау жіберу
curl 'http://127.0.0.1:8787/tcp'

# TCP арқылы example.com:80 серверіне түпнұсқа HTTP/1.0 сұрауын жіберу
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Репозиторий коды <https://mooncf-app.5kk.workers.dev/> мекенжайына да орналастырылған. Жоғарыдағы командалардағы `http://127.0.0.1:8787` мекенжайын онлайн мекенжаймен алмастырсаңыз, тікелей кіруге болады（онлайн TCP шектеулері 4-қадамда көрсетілген）.

### 2-қадам: жолдарды нөлдік көшіру（JS String Builtins）

JS String Builtins қолданылмаса, JS мен Wasm арасында жол алмасу үшін сызықтық жады арқылы кодтау-кодтан шығару және көшіру операциялары қажет болады. Бұл мүмкіндікті қосқаннан кейін MoonBit-тің `String` типі V8-дің нативті JS жол сілтемесіне тікелей сәйкес келеді, сондықтан функцияларға параметр жіберу, қайтару және жолдарды біріктіру кезінде сызықтық жады көшірілмейді.

Түпкі пакеттің конфигурация файлы `src/moon.pkg` мынадай:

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

`foreign_library` түпкі пакеттің хост қабаты шақыратын кітапхана модулі ретінде компиляцияланатынын білдіреді. Ішкі пакеттер `src/text/moon.pkg`, `src/fetch/moon.pkg` және `src/tcp/moon.pkg` `pkgtype(kind: "library")` ретінде белгіленіп, бірдей `wasm-gc` сілтеу параметрлерімен конфигурацияланған.

`src/app.mbt` кіру функциясын `#export_name(...)` арқылы экспорттайды, ал `src/text/text.mbt` стандартты жол әдістерін тікелей қолданады:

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

`"Hello 世界 👋"` жолы жіберілгенде, `/analyze` нүктесі `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` мәнін қайтарады. `👋` Emoji белгісі 2 UTF-16 код бірлігін алады, сондықтан `length()` мәні `11`, ал Unicode код нүктелері бойынша есептелетін `char_length()` мәні `10` болады; `rev()` функциясы да прокси жұбын бұзбайды.

Хост жағында `workerd.capnp` файлында үйлесімділік белгісін міндетті түрде қосуы керек:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Бұл белгі болмаса, `workerd` `wasm:js-string` элементін кәдімгі импорт ретінде іздеп, инстанциялау сәтсіз аяқталады.

`lib/wasm.js` арқылы `_build/mooncf.wasm` файлын талдаса, барлық статикалық импорттарды көруге болады:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 жол тұрақтысы бар global
```

Ал `workerd` іске қосылған кезде `GET /` сұрауын жіберсе, `WebAssembly.Module.imports()` тек `env` объектісін қайтарады, өйткені builtins функциялары мен жол тұрақтыларын embedder тікелей қамтамасыз етеді.

### 3-қадам: асинхронды `fetch`（JSPI）

`moonbitlang/core/async` модулінде әзірге `wasm-gc` оқиғалар циклін іске асыру жоқ, сондықтан `@async.sleep` функциясын тікелей шақыру `sleep() is unimplemented on WASM backend` қатесін береді. Бұл жобада асинхронды I/O-ға қосылу үшін JSPI қолданылады: MoonBit жағында синхронды функция жазу тәсілі сақталады, ал күту кезеңінде V8 Wasm шақыру стегін тоқтатып, кейін қалпына келтіреді.

Алдымен `src/fetch/fetch.mbt` файлында синхронды қолтаңба бойынша хосттың импорттау функциясы `env.fetch`-ті жариялаңыз:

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

Содан кейін `src/worker/wasm.js` екі жағында JSPI қаптауын жасаңыз: асинхронды импорттауды `WebAssembly.Suspending` арқылы қаптаңыз, ал асинхронды кіру нүктесін `WebAssembly.promising` арқылы `Promise` қайтаратын функция ретінде экспорттаңыз:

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

Тоқтату және қалпына келтіру процесін тексеру үшін `src/worker/upstream.js` файлында `await scheduler.wait(ms)` арқылы нақты асинхронды кідіріс жасалады:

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

`/fetch?path=/delay?ms=300&text=...` сұрауы жіберілгенде V8 `fetchSummary` арқылы Wasm-ға кіреді, `host_fetch` шақырылғанда `Suspending` импорттауына сәйкес келіп қазіргі стек фреймін тоқтатады; `upstream.js` жауабы қайтқан соң V8 стек фреймін қалпына келтіріп `summarize` орындауын жалғастырады және ақырында `Promise`-ті орындайды.

### 4-қадам: нативті TCP (`cloudflare:sockets`)

Шығатын TCP сол бір JSPI тетігін қайта пайдаланады. `src/tcp/tcp.mbt` файлы `host_tcp` импорттауын мәлімдеп, алғашқы 64 таңбаны қиып алып, қорытындыны қайтарады:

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

`src/worker/tcp.js` Cloudflare Workers-тың `connect()` әдісін шақырып, қосылым орнатып, ағын деректерін оқып-жазады; бір реттік оқу шегі — `MAX_BYTES = 65536`, аяқталғанда `finally` ішінде сокет жабылады:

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

`src/worker/wasm.js` файлы `tcpExchange` функциясына `try/catch` қосылған; қосылым қатесі орын алғанда MoonBit-ке `"TCP_ERROR: <қате мәліметі>"` қайтарылады.

Жергілікті іске қосу үшін `workerd`-ге жергілікті қайта айналу интерфейсі мен желіге кіруді рұсату қажет. `workerd.capnp` конфигурациясында `internet` қызметі бапталған:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Оған сәйкес берілген `lib/tcp-server.js` `127.0.0.1:19999` мекенжайын тыңдап, деректер келгенде `"echo:" + payload` мәнін қайта жазып, қосылымды жабады. Жергілікті дербес `workerd` ортасында `/tcp` тесттерінің бәрі сәтті өтеді; ағымдағы тестілік аккаунт Cloudflare өндірістік ортасында `connect()` орындағанда `TCP_ERROR: proxy request failed` қайтарады, сондықтан `./dist.js` әдепкі бойынша онлайн TCP тексерісін өткізіп жібереді, ал `CF_TEST_TCP=1 ./dist.js` арқылы оны міндетті орындауға болады.

### 5-қадам: көлемді оңтайландыру (`moon-wasm-opt`)

`lib/build.js` файлы `release` режимінде компиляциялаудан кейін MoonBit құралдар жинағына кіретін `moon-wasm-opt` (Binaryen 125) құралын шақырып, екінші кезеңді оңтайландыруды орындайды:

| Кезең | Көлем |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB-қа азайды, 35.9% төмендеу) |
| Brotli арқылы сығылғаннан кейін | `1.8 KB` |

Қолданылған команда:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Параметрлердің әсері үш топқа бөлінеді:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, сілтемелі типтер мен бірнеше қайтарым мәнін қолдауды қосады.
- `-O4 --converge`: ең жоғары деңгейдегі оңтайландыру және көлем өзгермейтінге дейін итерациялау.
- `--strip-debug --strip-producers --strip-target-features`: әзірлеу ақпараты мен іске қосылым кезіндегі метадеректер бөлімдерін алып тастайды.

Екі түрлі pass-ті қосуға болмайды: `--gto` / `--remove-unused-types` / `--type-merging` опциялары `--closed-world` болжамын талап етеді, ал ол хосттық `imports` бар кітапхана модульдерін бұзады; `--minify-imports` импорт атауларын қайта атап, `workerd` модульдері мен ішкі байланысу келісімдерін бұзады.

### 6-қадам: бағыттау, тестілеу және жариялау

#### HTTP бағыттауы

| Әдіс | Жол | Сипаттама |
| --- | --- | --- |
| `GET` | `/` | Іске қосылым, Wasm exports және JSPI қолдауы туралы ақпарат |
| `GET` | `/hello?name=World` | Мәтін MoonBit-ке беріліп, сәлемдесу тіркесімен біріктіріліп қайтарылады |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 ұзындығы, код нүктелері саны, алғашқы таңба, алғашқы 3 таңба, кері айналдырылған нәтиже |
| `POST` | `/echo` | Сұрау денесіндегі мәтін қайтарылады (POST емес әдістер үшін `405` қайтарылады) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI арқылы жоғарғы деңгейдегі `UPSTREAM.fetch` функциясын шақырады |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI арқылы `cloudflare:sockets` модулін шақырады |
| Басқалары | Басқа жолдар | `404` қатесімен бірге `{ error: "not_found" }` қайтарылады |

#### Автоматтандырылған тестілеу және жариялау

`./test.js` файлы кезең-кезеңімен үш кезеңді тексеруді орындайды: құрастырып көлемнің кішірейгенін растайды, `wasm:js-string` модулінің 5 exports-ы мен `wasm:js/string-constants` тұрақтыларын статикалық тексереді, сондай-ақ `workerd` және жергілікті TCP echo қызметін іске қосып, `lib/cases.js` файлындағы барлық HTTP/JSPI/TCP тестілік жағдайларын орындайды.

Өндірістік ортаға орналастыруды `./dist.js` және `lib/cloudflare.js` файлдары Cloudflare Workers REST API v4 интерфейсін тікелей шақыру арқылы жүзеге асырады, сондықтан `wrangler` орнату қажет емес. Орналастыру алдында `~/.config/token/cf.js` файлында (немесе `CF_CONFIG` арқылы көрсетілген жолда) `CF_ID` мен `CF_TOKEN` мәндерін экспорттаңыз:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers өңдеу рұқсаты бар API Token";
```

`./dist.js` орындалғаннан кейін скрипт `.wasm`-ді қайта жинап оңтайлыандырады, `mooncf-upstream` пен `mooncf-app`-ті жүктеп, `UPSTREAM`-ға байланыстырады, екеуіне де `workers.dev` поддомендерін іске қосады, содан кейін онлайн мекенжайда `onlineCases` тексерісін орындайды.

#### Жиі қолданылатын бұйрықтар

| Бұйрық | Сипаттама |
| --- | --- |
| `bun install` | Тәуелділіктерді орнату (`workerd` қоса алға) |
| `./build.js` | Жинау, оңтайландыру және `.wasm` мен Brotli өлшемін шығару |
| `./test.js` | Жинауды, статикалық import-тарды және жергілікті интеграциялық тесттерді орындау |
| `./dev.js` | Жергілікті `workerd`-ті (`127.0.0.1:8787`) және TCP echo қызметін (`127.0.0.1:19999`) іске қосу |
| `./dist.js` | Cloudflare-ге жариялау және онлайн тексеруді орындау |
| `CF_TEST_TCP=1 ./dist.js` | Жариялау және онлайн TCP тексеруді міндетті түрде орындау |

## Бес. Келесі қадамдар жоспары

Ағымдағы жоба `wasm-gc`, JS String Builtins, JSPI және `cloudflare:sockets` өзара іс-қимылын растады; болашақта бұл негізде қабілеттерді тәуелсіз PostgreSQL және Redis клиенттік кітапханаларға кеңейту жоспарланған:

1. **Сипаттық ағын беру қабаты (`mooncf/socket`)**: қазіргі бір реттік мәтіндік сұранысты ұзақ байланыстық екілік сипаттық ағын (`Bytes` / `Uint8Array`) оқу/жазу көпіріне айналдыру; `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` жаңарту мен уақыт шектеуін өңдеуді қолдау.
2. **Redis клиенті (`mooncf/redis`)**: таза MoonBit арқылы RESP2 / RESP3 ағынды талдау мен кодтауды іске асыру; `AUTH` / `HELLO`, жиі қолданылатын KV/Hash/List/ZSet бұйрықтарын, Pipeline және `MULTI` / `EXEC` қолдау.
3. **PostgreSQL клиенті (`mooncf/pg`)**: таза MoonBit арқылы Wire Protocol v3 іске асырылған, оған `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 аутентификациясы, Simple/Extended Query параметрленген сұраулар, транзакциялар және жиі қолданылатын типтерді декодтау кіреді.

## Алты. Пайдаланылған материалдар

- [MoonBit ресми блогы: JS String Builtins қолдауы туралы түсініктеме](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit ресми құжаттамасы](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC ұсынысының репозиторийі](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins ұсынысы](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) ұсынысы](https://github.com/WebAssembly/js-promise-integration)
- [V8 ресми блогы: WebAssembly JSPI API таныстырылды](https://v8.dev/blog/jspi)
- [Cloudflare workerd ашық кодты репозиторийі](https://github.com/cloudflare/workerd)
- [Cloudflare Workers құжаттамасы: TCP сокеттер (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers құжаттамасы: Үйлесімділік белгілері](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf онлайн демонстрациясының мекенжайы](https://mooncf-app.5kk.workers.dev/)
