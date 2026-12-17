# mooncf

MoonBit `wasm-gc` ба тусгаар `workerd`-ийн хамгийн жижиг практик төсөл. Одоогоор HTTP зам тавих, JS String Builtins-ийн нуулаг хуулбалт бүлэг, JSPI-ийн асинхрон `fetch` болон `cloudflare:sockets` TCP холболтыг амжилттай хөдөлгөж байна, оптимизаци хийсны дараа `.wasm` хэмжээ 4.0 KB (Brotli-аар нягтлуулснаар 1.8 KB).

Энэ суурь дээр төслийн дараагийн алхам нь Cloudflare `connect()`-д суурилсан, MoonBit `wasm-gc`-д хэрэглэх PostgreSQL (Wire Protocol v3) болон Redis (RESP2 / RESP3) эх ангийн холболтын санг бүрхэх юм.

## Нэг, Үндэс

Cloudflare Workers болон түүний нээлттэй эх кодын runtime `workerd` нь V8 Isolates дээр ажилладаг бөгөөд скриптын багийн хэмжээ, хөргөн эхлэлт хугацаанд чанд хязгаарлалттай. Ийм орчинд JavaScript бус хэл нэвтрүүлэхэд цаазыгт гол саадаас гурван зүйл байсан:

- **Runtime-ийн хэмжээ**: Хураалтын зэргэлт хэл (жишээ нь Go) нь ихэвчлэн runtime болон GC-г `.wasm`-д нэгтгэн хамт оруулдаг тул хэмжээ нь ихэвчлэн хэдэн MB-д хүрдэг; Rust-ийн хэмжээ бага ч бизнесийн логикд эзэлт ба `wasm-bindgen` наалдагчийг боловсруулах шаардлагатай.
- **Бүлгийн хөрвүүлэлт/шигтлэл зардал**: Уламжлалт Wasm-д эх ангийн бүлэг төрөл байхгүй, JS ба Wasm хоёрын хооронд бүлэг шилжүүлэх бүрт шугаман санах ойд UTF-8 / UTF-16 хөрвүүлэлт болон санах ойн хуулбарлалт хийх шаардлагатай.
- **Асинхрон I/O гоцлол**: Хажуугийн логик ихэнх нь `fetch` ба сүлжээний холболтод үндэслэдэг, уламжлалт синхрон Wasm нь JS `Promise`-ийг шууд хүлээж чадахгүй, Asyncify-ийн шилжээнд шилжвэл гарын бүтээгдлийн хэмжээг ихсүүлдэг.

MoonBit болон WebAssembly-ийн гурван шинж чанар нь эдгээр гурван төрлийн асуудлыг зэрэг шийддэг:

- **WasmGC**: Объектын байрлал болон хураалтын зэргэлтийг шууд эзлэгч V8 хөдөлгүүрт даатгадаг, `.wasm`-д runtime-ийг баглах шаардлагагүй.
- **JS String Builtins**: `wasm:js-string` болон `wasm:js/string-constants`-ийг ашиглан MoonBit `String`-ийг V8-д байх JS бүлэг объекттой шууд хамрагдуулж, нуулаг хуулбалт үсрэх болон илгээх боломжийг олгодог.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` болон `WebAssembly.promising`-ийг ашиглан V8-д Wasm-ийн дуудлагын иныг зогсоож сэргээх, ингэснээр MoonBit-ээр эзлэгчийн асинхрон API-г ихэнх синхрон бичлэгээр дуудаж чадах.

Эрт үеийн `workerd` нь тогтоосон `.wasm` модулийг уншихдаа JS String Builtins-д шаардагдах компилээрлэх параметрийг дамжуулаагүй, үүний улмаас `wasm:js-string` агуулсан модулийг илэрхийлэх боломжгүй байсан. Шинэ хувилбарын `workerd` (энэ өргөн байдлын `workerd@1.20261216.1` / V8 `16.0.141.12`) нь `wasm_esm_integration_builtins` нийцлэх тамга нэмсэн, мөн JSPI-г эх ангаар нийлүүлдэг, энэхүү хослол нь дотоод болон онлайн дээр бүрэн ажиллаж чадна.

## Хор, Зорилго

1. Шууд салгаж дахин ашиглах боломжтой MoonBit `wasm-gc` + `workerd` хамгийн жижиг төслийн хураанаар нийлүүлэх.
2. `JS String Builtins` нь ASCII, Хятад бичиг ба Emoji прокси хосууд дээр нуулаг хуулбалт хоорондын холбоо байдгийг баталгаажуулах.
3. JSPI-ийг дамжуулан асинхрон `fetch` ба `cloudflare:sockets` гарсан TCP холболтын байдгийг баталгаажуулах.
4. `moon-wasm-opt` хэмжээ бууруулах параметр, дотоод автоматжуулсан тест, Cloudflare API-ийн хувилбарлалтын скрипт нийлүүлж, дараагийн PostgreSQL / Redis холболтын сан бүрхэхэд суурь тавих.

## Гу, Байгууллага ба хэрэгслүүд

### Дуудлагын хамаарал

```mermaid
flowchart TD
    Client["HTTP Client (curl / хөтөч)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP зам тавих"]
        WasmJS["src/worker/wasm.js — JSPI хучуур (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Дуудлагын экспортын функц"| WasmJS
        WasmJS <-->|"Нуулаг хуулбалт String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI зогсоол/сэргээл)"| Upstream
        Wasm -.->|"env.tcp (JSPI зогсоол/сэргээл)"| TcpJS
    end

    TcpJS -->|"connect() гарсан TCP"| TcpSrv["TCP сервер (127.0.0.1:19999 / нийтэд нээлттэй)"]
```

`index.js` нь хүсэлтийг хүлээн авч зам тавихыг хариуцдаг, `wasm.js` нь `.wasm`-ийг илэрхийлж JSPI-ийг ашиглан асинхрон чадлыг холбодог, бүлэг боловсруулалт ба үр дүнгийн цуглуулалт нь `_build/mooncf.wasm`-д ажилладаг.

### Каталог жагсаалт

**MoonBit эх код (`src/`)**

- `src/moon.pkg`: Гэрийн багцын тохиргоо, `foreign_library` төрөл болон `wasm-gc` холболтын сонголтыг мэдэгдэнэ
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange`-ыг экспортлоно
- `src/text/`: `text.mbt` болон `moon.pkg`, бүлэг нэгтгэх ба Unicode-ийн шинжилгээ
- `src/fetch/`: `fetch.mbt` болон `moon.pkg`, `env.fetch`-ийг импорлож хариу төгсгөлийг буцаана
- `src/tcp/`: `tcp.mbt` ба `moon.pkg`, `env.tcp` импортолж TCP хариу дүнг үүсгэнэ

**Worker эзэн давхарга (`src/worker/`)**

- `src/worker/index.js`: `workerd` нээлт ба HTTP маршрутруулах
- `src/worker/wasm.js`: wasm-ийг инстанциалж, JSPI-аар `fetch` / `tcp`-ийг хуулна
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` унших-бичих гүйцэтгэл
- `src/worker/upstream.js`: `scheduler.wait()` хохиролттой дээд эх үүсвэрийн Worker

**Тохиргоо ба скрипт (үнд каталог ба `lib/`)**

- `workerd.capnp`: локал тусгаар `workerd` тохиргоо
- `moon.mod`, `package.json`: MoonBit модуль ба Bun хамаарлын жагсаалт
- `build.js` / `lib/build.js`: MoonBit компиляц, `moon-wasm-opt`-аар шимэх ба Brotli хэмжээний тооцоо
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: статик imports шалгалт ба `workerd` интегралчилсан тест
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: локал `workerd` ба TCP echo үйлчилгээг эхлүүлэх
- `dist.js` / `lib/cloudflare.js`: Cloudflare API-аар Worker-ийг хуулж онлайн баталгаажуулах

### Хэрэгслүүдийн зах хувилбар

| Хэрэгсэл | Хувилбар |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Алхам алхмаар эхэлье

### 1-р алхам: эхлүүлж ажиллуулах

Хамаарлуудаа суулгасны дараа `./test.js`-ийг ажиллуулаад, энэ машин дээрх MoonBit, Bun болон `workerd` нь зөв хамтарч ажиллаж байгааг баталгаажуул:

```sh
bun install
./test.js
```

Тест амжилттай эрсэтэл дараах гаралт гарна:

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

Маршрутраг бие даан хүсэлт хийх хэрэгтэй бол `./dev.js`-ийг ажиллуулаад локал үйлчилгээг эхлүүл. Энэ скрипт `127.0.0.1:8787` (HTTP) болон `127.0.0.1:19999` (TCP echo)-ийг нэг үед нь сонсоно:

```sh
./dev.js
```

Дараа нь `curl`-ээр интерфэйсийг баталгаажуулж болно:

```sh
# Ажиллагааны орчин, экспортлогдсон функц болон JSPI дэмжлэгийн байдал
curl http://127.0.0.1:8787/

# Хятад хэлний параметр өгч, мэндэлэх хэмжигдэхүүн буцаана
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, хятад болон Emoji-ийг хольсон хэмжигдэхүүний шинжилгээ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST олон мөр текст өгөх ба буцаах
curl -X POST --data-binary 'line1
Сайн уу 👋' http://127.0.0.1:8787/echo

# JSPI-аар асинхрон дээд эх үүсвэрийн хохиролттой интерфэй руу хүсэлт
curl 'http://127.0.0.1:8787/fetch'

# JSPI ба connect()-ээр локал 19999 портын TCP echo үйлчилгээнд хүсэлт
curl 'http://127.0.0.1:8787/tcp'

# TCP-ээр example.com:80 руу эх үүсвэрийн HTTP/1.0 хүсэлт илгээх
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Хагалбааны код мөн <https://mooncf-app.5kk.workers.dev/>-д нийлүүлсэн бөгөөд дээрх команд дахь `http://127.0.0.1:8787`-ийг онлайн хаягаар солиод шууд хандах боломжтой (онлайн TCP-ийн хязгаарлалтыг 4-р алхамд харуулав).

### 2-р алхам: Хэмжигдэхүүний нууль хуулбалт (JS String Builtins)

JS String Builtins байхгүй үед JS ба Wasm хооронд хэмжигдэхүүн солилцохын тулд шугаман дүүргэлтээр кодлол хөрвүүлэлт болон хуулбалт хийх шаардлагатай. Энэ үзэгдлийг нээснээр MoonBit-ийн `String` нь V8-ийн эх үүсвэрийн JS хэмжигдэхүүний заалгуудтай шууд тохирох бөгөөд функц параметр дамжуулалт, буцаалт болон хэмжигдэхүүн холбоосын үед шугаман дүүргэлтийг хуулах хэрэггүй болно.

Үнд багийн тохиргооны файлын `src/moon.pkg` дараах байдлаар байна:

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

`foreign_library` нь үнд багийг эзэн зүг дуудлагад зориулсан сангийн модуль болгон компиляц хийхийг илэрхийлнэ. Хүүхдийн баг `src/text/moon.pkg`, `src/fetch/moon.pkg` болон `src/tcp/moon.pkg`-ийг `pkgtype(kind: "library")` болгон мэдэгдсэн бөгөөд ижил `wasm-gc` холбоосын параметрыг тохирсон.

`src/app.mbt` нь `#export_name(...)`-ээр нээлтийн функцийг экспортлох, `src/text/text.mbt` нь стандарт хэмжигдэхүүний аргуудыг шууд хэрэглэнэ:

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

`"Hello 世界 👋"`-ийг оруулбал `/analyze` нь `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` буцаана. Emoji `👋` нь UTF-16-ийн 2 код нэгж эзэлдэг тул `length()` нь `11`, Unicode код цэгээр тоолсон `char_length()` нь `10`, `rev()` нь суугах хосыг задлахгүй.

Эзэн зүг нь `workerd.capnp`-д нийцэлтийн тэмдгийг нээх ёстой:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Хэрэв энэ тэмдэг тусааргүй бол `workerd` нь `wasm:js-string`-ийг хэвтлэх import хайлт гэж үзэж, инстанциаци алдаатай болно.

`lib/wasm.js`-ээр `_build/mooncf.wasm`-ийг зааглахад бүх статик imports харагдах:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 хэмжигдэхүүн тогтмол global
```

Харин `workerd` ажиллагааны үед `GET /`-д хандахад `WebAssembly.Module.imports()` зөвхөн `env`-ийг буцаана, учир нь builtins болон хэмжигдэхүүн тогтмолуудыг embedder шууд өгсөн байдаг.

### 3-р алхам: Асинхрон `fetch` (JSPI)

`moonbitlang/core/async` одоогоор `wasm-gc` үйл явдлын мөчлөгийн гүйцэтгэлгүй бөгөөд шууд `@async.sleep`-ийг дуудбалд `sleep() is unimplemented on WASM backend` алдаа гарах болно. Энэ төслөөр асинхрон I/O-д JSPI-г ашиглахад: MoonBit хэсэгт синхрон функц бичлэг хэвээр үлдээх бөгөөд хүлээх үеэр V8 нь Wasm дуудлагын савыг түр зогсоож сэргээдэг.

Эхлээд `src/fetch/fetch.mbt`-д синхрон гарын үсгээр хостын импортлогч функц `env.fetch`-ийг зарлана:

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

Дараа нь `src/worker/wasm.js`-ийн хоёр талд JSPI багцыг бэлднэ: асинхрон импортыг `WebAssembly.Suspending`-ээр багцлаж, асинхрон эхлэлийн цэгийг `WebAssembly.promising`-ээр `Promise` буцаадаг функц болгон экспортолно:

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

Тасалдлага болон сэргээн зайлуулалтыг шалгахын тулд `src/worker/upstream.js` нь `await scheduler.wait(ms)` ашиглан бодит асинхрон саатал үүсгэнэ:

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

`/fetch?path=/delay?ms=300&text=...` хүсэлт ирэхэд V8 нь `fetchSummary`-аар дамжин Wasm руу орж, `host_fetch`-ийг дуудсан даруйд `Suspending` импорттой тулгарч тухайн стекийн фреймыг тасалдаг; `upstream.js` хариу ирэхэд V8 нь стекийн фреймыг сэргээж, `summarize`-ийг үргэлжлүүлэн гүйцэтгэж, эцэст нь `Promise`-ийг биелүүлнэ.

### 4-р алхам: Натив TCP (`cloudflare:sockets`)

Гадагш чиглэсэн TCP нь мөн адил JSPI механизмыг ашиглана. `src/tcp/tcp.mbt`-д `host_tcp` импортыг зарлаж, эхний 64 тэмдэгтийг авч дүгнэлт болгон буцаана:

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

`src/worker/tcp.js` нь Cloudflare Workers-ийн `connect()`-ийг дуудан холбоо тогтоож, урсгал өгөгдлийг уншиж бичнэ. Нэг удаагийн уншилтын дээд хязгаар нь `MAX_BYTES = 65536` бөгөөд дуусахад `finally`-д сокетийг хаана:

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

`src/worker/wasm.js` нь `tcpExchange`-д `try/catch` нэмсэн тул холбооны алдаа гарвал MoonBit руу `"TCP_ERROR: <алдааны мэдээлэл>"` буцаана.

Локал горимд ажиллуулахын тулд `workerd`-д локал loopback болон сүлжээнд хандах эрх өгөх шаардлагатай. `workerd.capnp`-д `internet` үйлчилгээг тохируулсан:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Хамт ашиглах `lib/tcp-server.js` нь `127.0.0.1:19999`-д сонсож, өгөгдөл хүлээн авмагцаа `"echo:" + payload` гэж буцааж холбоог хаана. Локал тусдаа `workerd`-д `/tcp` тестүүд бүгд амжилттай; одоогийн тестийн аккаунтаар Cloudflare-ийн онлайн орчинд `connect()` дуудсан үед `TCP_ERROR: proxy request failed` буцаж байгаа тул `./dist.js` онлайн TCP шалгалтыг анхнаас нь алгасах бөгөөд `CF_TEST_TCP=1 ./dist.js` ашиглан хүчээр ажиллуулах боломжтой.

### 5-р алхам: Хэмжээг оновчлох (`moon-wasm-opt`)

`lib/build.js` нь `release` компиляцийн дараа MoonBit хэрэгслийн цогцод багтдаг `moon-wasm-opt`-ыг (Binaryen 125) дуудан дахин оновчлол хийнэ:

| Алхам | Хэмжээ |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB, буюу 35.9%-иар буурсан) |
| Brotli-аар шахсаны дараа | `1.8 KB` |

Ашигласан командууд:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Параметрүүдийн үүргийг гурван бүлэгт хуваасан:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, лавлагааны төрөл болон олон утга буцаах дэмжлэгийг идэвхжүүлнэ.
- `-O4 --converge`: Хамгийн өндөр түвшний оновчлол хийж, хэмжээ өөрчлөгдөхгүй болтол давтан гүйцэтгэнэ.
- `--strip-debug --strip-producers --strip-target-features`: Тогтмолын мэдээлэл болон ажиллагааны үеийн бус метадата хэсгүүдийг арилгана.

Идэвхжүүлж болохгүй хоёр төрлийн pass бий: `--gto` / `--remove-unused-types` / `--type-merging` нь `--closed-world` таамаглал шаарддаг тул хостын `imports` бүхий библиотекийн модулиудыг алдагдуулна; `--minify-imports` нь импортлогч нэрсийг өөрчилж, `workerd`-ийн модуль болон дотоод холбогчийн тохиролцоог алдагдуулна.

### 6-р алхам: Замчлал, тест болон тараах

#### HTTP замчлал

| Арга | Зам | Тайлбар |
| --- | --- | --- |
| `GET` | `/` | Ажиллагааны үеийн мэдээлэл, wasm exports болон JSPI дэмжлэгийн талаарх мэдээлэл |
| `GET` | `/hello?name=World` | Тэмдэгтийн цувааг MoonBit руу дамжуулж, мэндчилгээг нийлүүлэн буцаана |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 урт, кодын цэгийн тоо, эхний тэмдэгт, эхний 3 тэмдэгт, эргүүлсэн үр дүн |
| `POST` | `/echo` | Хүсэлтийн биеийн тэмдэгтийн цувааг буцаан илгэнэ (POST биш бол `405` буцаана) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit нь JSPI-аар дамжин дээд урсгалын `UPSTREAM.fetch`-ийг дуудна |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit нь JSPI-аар дамжин `cloudflare:sockets`-ийг дуудна |
| Бусад | Бусад зам | `404` `{ error: "not_found" }` буцаана |

#### Автомат тест болон тараах

`./test.js` нь дараах гурван шатны шалгалтыг дараалан гүйцэтгэнэ: барилгын дараа хэмжээ багассаныг шалгах, `wasm:js-string`-ийн 5 экспортыг болон `wasm:js/string-constants`-ийн тогтмолуудыг статик шалгах, `workerd` болон локал TCP echo үйлчилгээг ажиллуулж, `lib/cases.js`-д буй бүх HTTP/JSPI/TCP тестийн тохиолдлыг гүйцэтгэх.

Онлайн тараах ажиллагааг `./dist.js` болон `lib/cloudflare.js` нь Cloudflare Workers REST API v4-ийг шууд дуудан гүйцэтгэдэг тул `wrangler` суулгах шаардлагагүй. Тараахаас өмнө `~/.config/token/cf.js`-д (эсвэл `CF_CONFIG`-оор заасан замд) `CF_ID` болон `CF_TOKEN`-ыг экспортолно:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers-д засвар хийх эрх бүхий API Token";
```

`./dist.js`-ийг гүйцэтгэсний дараа скрипт `.wasm`-ийг дахин компиляци, оновчлох, `mooncf-upstream` болон `mooncf-app`-ийг татаж оруулж `UPSTREAM`-тай холбож, хоёулангийн `workers.dev` дэд домэйнийг идэвхжүүлж, дараа нь онлайн хаягууд дээр `onlineCases` шалгалтыг гүйцэтгэнэ.

#### Түгээмэл ашигладаг командууд

| Команд | Тайлбар |
| --- | --- |
| `bun install` | Хамаарлуудыг (`workerd`-ийг багтаан) суулгана |
| `./build.js` | Бүтээж, оновчлох болон `.wasm` болон Brotli хэмжээг гаргана |
| `./test.js` | Бүтээлтийн, статик imports болон орон нутгийн интеграцийн тестүүдийг гүйцэтгэнэ |
| `./dev.js` | Орон нутгийн `workerd` (`127.0.0.1:8787`) болон TCP echo үйлчилгээг (`127.0.0.1:19999`) эхлүүлнэ |
| `./dist.js` | Cloudflare-д тавьж, онлайн баталгаажуулалтыг гүйцэтгэнэ |
| `CF_TEST_TCP=1 ./dist.js` | Тавьж, онлайн TCP шалгалтыг заавал гүйцэтгэнэ |

## Тав. Цаашдын төлөвлөгөө

Одоогийн төсөл нь `wasm-gc`, JS String Builtins, JSPI болон `cloudflare:sockets`-ийн харилцан ажиллах аргыг аль хэдийн баталгаажуулсан. Цаашид үүнийг үндэслэн чадваруудыг тусдаа PostgreSQL болон Redis клиентийн сан болгон өргөжүүлэхээр төлөвлөж байна:

1. **Байт урсгалын дамжуулах давхарга (`mooncf/socket`)**: Одоогийн нэг удаагийн текст хүсэлтийг урт холболттой хоёртын байт урсгалын (`Bytes` / `Uint8Array`) унших-бичих гүүр болгон өөрчилж, `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` шинэчлэл болон хугацаа дуусгах боломжийг дэмжинэ.
2. **Redis клиент (`mooncf/redis`)**: Цэвэр MoonBit-ээр RESP2 / RESP3 урсгалын задлал болон кодчлолыг хэрэгжүүлж, `AUTH` / `HELLO`, түгээмэл KV/Hash/List/ZSet командууд, Pipeline болон `MULTI` / `EXEC`-ийг дэмжинэ.
3. **PostgreSQL клиент (`mooncf/pg`)**: Цэвэр MoonBit-ээр Wire Protocol v3-ийг хэрэгжүүлж, `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 баталгаажуулалт, Simple/Extended Query параметртэй асуулга, транзакц болон түгээмэл төрлүүдийн декодчлолыг багтаана.

## Зургаа. Лавлах материал

- [MoonBit-ийн албан ёсны блог: JS String Builtins-ийн дэмжлэгийн тайлбар](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit-ийн албан ёсны баримт бичиг](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC саналын репозитори](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins санал](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) санал](https://github.com/WebAssembly/js-promise-integration)
- [V8-ийн албан ёсны блог: WebAssembly JSPI API-ийг танилцуулна](https://v8.dev/blog/jspi)
- [Cloudflare workerd нээлттэй эхийн репозитори](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-ийн баримт бичиг: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-ийн баримт бичиг: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf-ийн онлайн демонстрацийн хаяг](https://mooncf-app.5kk.workers.dev/)
