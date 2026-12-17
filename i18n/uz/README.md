# mooncf

MoonBit `wasm-gc` va mustaqil `workerd` asosidagi minimal amaliy loyiha. Hozirda HTTP yo‘llari, JS String Builtins orqali nol ko‘chirishli satrlar, JSPI asinxron `fetch` hamda `cloudflare:sockets` TCP ulanishlari muvaffaqiyatli ishlatilmoqda; optimizatsiyadan so‘ng `.wasm` hajmi 4.0 KB (Brotli siqilgandan keyin 1.8 KB) ni tashkil etadi.

Ushbu bazaga tayangan holda, loyihaning keyingi bosqichi Cloudflare `connect()` asosida MoonBit `wasm-gc` uchun PostgreSQL (Wire Protocol v3) va Redis (RESP2 / RESP3) mahalliy ulanish kutubxonalarini yopishtirishdan iborat.

## I. Umumiy ma'lumot

Cloudflare Workers va uning ochiq kodli

- **Ish vaqti hajmi**: chiqindilarni yig'ish mexanizmi (GC) bor tillar (masalan, Go) odatda runtime va GC'ni birga `.wasm`'ga joylashtiradi, hajmi ko'pincha bir necha MB'ga yetadi; Rust hajmi kichik bo'lsa-da, biznes logikasida egalikni boshqarish va `wasm-bindgen` yelim funksiyalarini yechish talab etiladi.
- **Satrlarni kodlash va dekodlash xarajatlari**: an'anaviy Wasm'da mahalliy satr turi mavjud emas; JS va Wasm o'rtasida satr uzatilganda har safar chiziqli xotirada UTF-8 / UTF-16 konversiyasi va xotirani ko'chirish bajariladi.
- **Asinxron I/O moslashuvi**: chekka logika katta hajmda `fetch` va tarmoq ulanishlariga tayanadi; an'anaviy sinkron Wasm JS `Promise`'ni to'g'ridan-to'g'ri kutib bo'lmaydi, Asyncify instrumentatsiyasiga o'tilsa mahsulot hajmi yanada oshadi.

MoonBit va uchta WebAssembly xususiyati bu uch turdagi muammoni bir vaqtda hal qiladi:

- **WasmGC**: obyekt joylashuvi va chiqindilarni yig'ish to'g'ridan-to'g'ri mezbon V8 dvigateliga topshiriladi, `.wasm` ichiga runtime qadoqlash shart emas.
- **JS String Builtins**: `wasm:js-string` va `wasm:js/string-constants` orqali MoonBit `String` V8'dagi JS satr obyektlariga to'g'ridan-to'g'ri moslashtiriladi, bu parametrlarni va qaytish qiymatlarini ko'chirishsiz uzatish imkonini beradi.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` va `WebAssembly.promising` orqali V8 Wasm chaqiruv dastasini to'xtatadi va qayta tiklaydi, shunda MoonBit oddiy sinkron yozuv bilan mezbonning asinxron API'larini chaqira oladi.

Avvalgi `workerd` statik `.wasm` modullarini yuklaganda JS String Builtins uchun zarur kompilyatsiya parametrlarini uzatmagan, bu esa `wasm:js-string` o'z ichida olib boradigan modullar instansiyalanishining muvaffaqiyatsiz tugashiga olib keldi. Yangi `workerd` (bu maqolada tasdiqlangan versiya `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` moslik belgisini qo'shdi hamda JSPI'ni mahalliy darajada taqdim etdi, natijada ushbu yechim lokal va onlayn muhitda to'liq ishlashi mumkin bo'ldi.

## II. Maqsadlar

1. To'g'ridan-to'g'ri ochib ishlatish va qayta foydalanish mumkin bo'lgan MoonBit `wasm-gc` + `workerd` minimal loyiha shablonini taqdim etish.
2. `JS String Builtins` ASCII, xitoycha yozuvlar va Emoji proksi jui bo'yicha ko'chirishsiz o'zaro ishlashini tasdiqlash.
3. JSPI orqali asinxron `fetch` va `cloudflare:sockets` tashqi TCP ulanishlarini ko'priklashni tasdiqlash.
4. `moon-wasm-opt` hajmni qisqartirish parametrlarini, lokal avtomatik testlar va Cloudflare API orqali chiqarish skriptlarini berib, kelajakda PostgreSQL / Redis ulanish kutubxonalarini qadoqlash uchun asos yaratish.

## III. Tuzilma va vositalar zanjiri

### Chaqiruv munosabatlari

```mermaid
flowchart TD
    Client["HTTP Mijoz (curl / brauzer)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP yo'llari"]
        WasmJS["src/worker/wasm.js — JSPI qadoqlashi (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM xizmat bog'lanishi"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Eksport qilingan funksiyani chaqirish"| WasmJS
        WasmJS <-->|"Ko'chirishsiz String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI to'xtatish/tiklash)"| Upstream
        Wasm -.->|"env.tcp (JSPI to'xtatish/tiklash)"| TcpJS
    end

    TcpJS -->|"connect() tashqi TCP"| TcpSrv["TCP xizmati (127.0.0.1:19999 / ommaviy tarmoq)"]
```

`index.js` so'rovlarni qabul qilish va yo'llarni taqsimlash uchun javobgar, `wasm.js` esa `.wasm`'ni instansiyalash va JSPI orqali asinxron imkoniyatlarni ko'priqlash uchun javobgar; satrlarni qayta ishlash va natijalarni yig'ish `_build/mooncf.wasm` ichida amalga oshiriladi.

### Katalog ro'yxati

**MoonBit manba kodlari (`src/`)**

- `src/moon.pkg`: ildiz paket konfiguratsiyasi, `foreign_library` turini va `wasm-gc` ulanish parametrlarini e'lon qiladi
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` funksiyalarini eksport qiladi
- `src/text/`: `text.mbt` va `moon.pkg`, satrlarni biriktirish va Unicode tahlili
- `src/fetch/`: `fetch.mbt` va `moon.pkg`, `env.fetch`'ni import qilish va javob xulosasini qaytarish
- `src/tcp/`: `tcp.mbt` va `moon.pkg`, `env.tcp` import qilinadi va TCP javob xulosasi qaytariladi

**Worker gastiz qatlami (`src/worker/`)**

- `src/worker/index.js`: `workerd` kirish nuqtasi va HTTP yoʻnalishlari
- `src/worker/wasm.js`: wasm nusxasi yaratish, `fetch` / `tcp` ni JSPI orqali oʻrash
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` oʻqish-yozish amaliyoti
- `src/worker/upstream.js`: `scheduler.wait()` kechikishi bilan yuqori oqim Worker

**Sozlamalar va skriptlar (ildiz papka va `lib/`)**

- `workerd.capnp`: lokal mustaqil `workerd` sozlamasi
- `moon.mod`, `package.json`: MoonBit modul va Bun bogʻliqliklar roʻyxati
- `build.js` / `lib/build.js`: MoonBit kompilyatsiyasi, `moon-wasm-opt` siqish va Brotli hajm statistikasi
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: statik importlar tekshiruvi va `workerd` integratsion testlari
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: lokal `workerd` va TCP echo xizmatini ishga tushirish
- `dist.js` / `lib/cloudflare.js`: Cloudflare API orqali Worker yuklash va onlayn tekshiruv

### Asboblar zanjiri versiyasi

| Asbob | Versiya |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Toʻrtinchi, bosqichma-bosqich amalda

### 1-qadam: Avval ishga tushiring

Bogʻliqliklarni oʻrnatgach `./test.js` ni ishga tushiring va lokal MoonBit, Bun hamda `workerd` toʻgʻri ishlashini tasdiqlang:

```sh
bun install
./test.js
```

Testlar muvaffaqiyatli oʻtganidan soʻng chiqish shunday:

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

Har bir yoʻnalishga qoʻlda soʻrov yuborish uchun `./dev.js` ni ishga tushiring. Bu skript bir vaqtda `127.0.0.1:8787` (HTTP) va `127.0.0.1:19999` (TCP echo) portlarni dinolaydi:

```sh
./dev.js
```

Soʻngra `curl` orqali interfeysni tekshiring:

```sh
# Ishga tushirilish, eksport qilingan funksiya va JSPI qoʻllab-quvvatlash holati
curl http://127.0.0.1:8787/

# Xitoycha parametr kiritiladi, salomlashish qatami qaytariladi
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, xitoycha va Emoji aralashtirilgan qatam tahlili
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST koʻp qatorli matn ketma-ketligi
curl -X POST --data-binary 'line1
Salom 👋' http://127.0.0.1:8787/echo

# JSPI orqali ainkron soʻrov bilan yuqori oqim kechikish interfeysi
curl 'http://127.0.0.1:8787/fetch'

# JSPI va `connect()` orqali lokal 19999 port TCP echo xizmatiga soʻrov
curl 'http://127.0.0.1:8787/tcp'

# TCP orqali example.com:80 ga xom HTTP/1.0 soʻrov yuborish
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Repository kodi <https://mooncf-app.5kk.workers.dev/> ga ham deploy qilingan. Yuqoridagi buyuruvlardagi `http://127.0.0.1:8787` ni onlayn manzilga almashtirsangiz toʻgʻridan-toʻgʻri kirishingiz mumkin (onlayn TCP cheklovlari 4-qadamda keltirilgan).

### 2-qadam: Qatamlar nusxasiz (JS String Builtins)

JS String Builtins mavjud boʻlmasa, JS va Wasm oʻrtasida qatamlar almashinuvi chiziqli xotira orqali kodlash oʻzgarishi va nusxalanishni talab qiladi. Ushbu xususiyat yoqilgach, MoonBit `String` toʻgʻridan-toʻgʻri V8 nativ JS qatama ishorasiga mos keladi; funksiya parametrlarini uzatish, qaytish va qatam qoʻshishda chiziqli xotira nusxalanmaydi.

Ildiz paket sozlamalar fayli `src/moon.pkg` quyidagicha:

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

`foreign_library` ildiz paket gastiz uchun chaqiriladigan kutubxona moduli sifatida kompilyatsiya qilinishini koʻrsatadi. Boʻlim paketlari `src/text/moon.pkg`, `src/fetch/moon.pkg` va `src/tcp/moon.pkg` `pkgtype(kind: "library")` sifatida deklaratsiya qilingan va bir xil `wasm-gc` bogʻlash sozlamalari qoʻllanilgan.

`src/app.mbt` `#export_name(...)` orqali kirish funksiya eksport qiladi, `src/text/text.mbt` esa standart qatam metodlaridan toʻgʻridan-toʻgʻri foydalanadi:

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

`"Hello 世界 👋"` kiritilganda, `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` qaytaradi. Emoji `👋` 2 ta UTF-16 kod birlik egallaydi, shuning uchun `length()` `11` ga, Unicode kod nuqtalari boʻyicha sanaladigan `char_length()` `10` ga teng, `rev()` esa proksi juftlarini buzmaydi.

Gastiz tomonida `workerd.capnp` da moslik belgisini ochildi kerak:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Bu belgi boʻlmasa, `workerd` `wasm:js-string` ni oddiy import sifatida qidiradi va nusxalash muvaffaqiyatsizlikka olib keladi.

`lib/wasm.js` orqali `_build/mooncf.wasm` ni tahlil qilsangiz, barcha statik importlarni koʻrasiz:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 ta qatam doimiy global
```

`workerd` ishga tushirilganda `GET /` ga murojaat qilganda, `WebAssembly.Module.imports()` faqat `env` ni qaytaradi, chunki builtins va qatam doimiylari embedder tomonidan toʻgʻridan-toʻgʻri taqdim etilgan.

### 3-qadam: Ainkron `fetch` (JSPI)

`moonbitlang/core/async` hozircha `wasm-gc` hodisalar aylanishi amaliyotiga ega emas, `@async.sleep` ni toʻgʻridan-toʻgʻri chaqirsa `sleep() is unimplemented on WASM backend` xatosi chiqadi. Bu loyihada JSPI orqali ainkron I/O ulanadi: MoonBit tomonida sinkron funksiya uslub saqlanadi, kutish davrida V8 Wasm chaqiruv stogini toʻxtatadi va tiklaydi.

Avval `src/fetch/fetch.mbt` da sinxron imzo bo'yicha host import funksiyasi `env.fetch` ni e'lon qiling:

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

Keyin `src/worker/wasm.js` ning ikkala tomonida JSPI o'ramasini to'g'ri so'zing: asinxron importlarni `WebAssembly.Suspending` bilan o'rang, asinxron kiritish nuqtalarini `WebAssembly.promising` orqali `Promise` qaytaruvchi funksiyalar sifatida eksport qiling:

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

To'xtatish va tiklash jarayonini tasdiqlash uchun `src/worker/upstream.js` `await scheduler.wait(ms)` yordamida haqiqiy asinxron kechikishni yaratadi:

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

`/fetch?path=/delay?ms=300&text=...` so'rovi yuborilganda V8 `fetchSummary` orqali Wasm'ga kiradi, `host_fetch` chaqirilganda `Suspending` importiga tegib joriy tashqi ramkani to'xtatadi; `upstream.js` javobi qaytgach V8 tashqi ramkani tiklaydi, `summarize` ni davom ettiradi va nihoyat `Promise` ni amalga oshiradi.

### 4-qadam: Native TCP (`cloudflare:sockets`)

Chiqish yo'nalishidagi TCP xuddi shu JSPI mexanizmida foydalanadi. `src/tcp/tcp.mbt` `host_tcp` importini e'lon qilib, birinchi 64 tani olib xulosani qaytaradi:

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

`src/worker/tcp.js` Cloudflare Workers `connect()` ni chaqirib ulanishni o'rnatadi va oqim ma'lumotlarini o'qiydi/yozadi, yagona o'qish chegarasi `MAX_BYTES = 65536`, yakunida `finally` blokida socket yopiladi:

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

`src/worker/wasm.js` da `tcpExchange` ga `try/catch` qo'shilgan, ulanish xatoligi yuz berishda MoonBit'ga `"TCP_ERROR: <xatolik ma'lumotlari>"` qaytariladi.

Mahalliy ishga tushirishda `workerd` ga mahalliy loopback va tarmoqga kirish ruxsati berilishi lozim. `workerd.capnp` da `internet` xizmati sozlangan:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Mos `lib/tcp-server.js` `127.0.0.1:19999` da kuzatib turadi, ma'lumot kelgach `"echo:" + payload` ni qaytaradi va ulanishni yopadi. Mahalliy mustaqil `workerd` da `/tcp` testlari to'liq o'tadi; joriy test hisobi Cloudflare onlaynda `connect()` chaqirishida `TCP_ERROR: proxy request failed` qaytaradi, shuning uchun `./dist.js` onlayn TCP tekshiruvini standrt holatda o'tkazib yuboradi, `CF_TEST_TCP=1 ./dist.js` orqali majburiy ishga tushirish mumkin.

### 5-qadam: Hajm optimallashtirish (`moon-wasm-opt`)

`lib/build.js` `release` kompilyatsiyasidan so'ng MoonBit asbob zanjirining o'ziga kiruvchi `moon-wasm-opt` (Binaryen 125) ni ikkinchi bosqich optimallashtirish uchun chaqiradi:

| Bosqich | Hajm |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB kamaydi, 35.9% pasayish) |
| Brotli siqilgandan so'ng | `1.8 KB` |

Ishlatilgan buyruqlar quyidagicha:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrlar ta'siri uch guruhga bo'linadi:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, reference type va ko'p qiymatli qaytarish qo'llab-quvvatlashini yoqadi.
- `-O4 --converge`: Eng yuqori darajadagi optimallashtirish va hajm o'zgarmaguncha iteratsiya qilish.
- `--strip-debug --strip-producers --strip-target-features`: debug ma'lumotlari va runtime bo'lmagan metadani o'chiradi.

Ikki turdagi pass ishga tushirib bo'lmaydi: `--gto` / `--remove-unused-types` / `--type-merging` `--closed-world` farazini talab qilib, host `imports` ga ega kutubxona modulalarini buzadi; `--minify-imports` import nomlarini o'zgartirib, `workerd` ning modul va ichki bog'lanish kelishuvlarini buzadi.

### 6-qadam: Marshrutlar, testlar va nashr

#### HTTP marshrutlar

| Usul | Yo'l | Izoh |
| --- | --- | --- |
| `GET` | `/` | Runtime, wasm eksportlari va JSPI qo'llab-quvvatlash ma'lumotlari |
| `GET` | `/hello?name=World` | Satr MoonBit'ga uzatiladi, salomlashma birlashtirilgach qaytariladi |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 uzunligi, kod nuqsoni soni, birinchi belgi, birinchi 3 belgi, teskari natija |
| `POST` | `/echo` | So'rov tana satrining qayta yuborilishi (POST bo'lmagan holatlarda `405` qaytariladi) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI orqali yuqori oqim `UPSTREAM.fetch` ni chaqiradi |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI orqali `cloudflare:sockets` ni chaqiradi |
| Boshqa | Boshqa yo'llar | `404` `{ error: "not_found" }` qaytariladi |

#### Avtomlashtirilgan testlar va nashr

`./test.js` bosqichma-bosqich uch bosqichli tekshiruvni amalga oshiradi: kompilyatsiya va hajm kamayishini tasdiqlash, `wasm:js-string` ning 5 ta eksporti va `wasm:js/string-constants` doimiylarini statik tekshirish, `workerd` va mahalliy TCP echo xizmatini ishga tushirib `lib/cases.js` dagi barcha HTTP/JSPI/TCP holatlarni o'tkazish.

Onlayn joylash `./dist.js` va `lib/cloudflare.js` tomonidan Cloudflare Workers REST API v4'ga to'g'ridan-to'g'ri qo'ng'iroq qilib amalga oshiriladi, `wrangler` o'rnatish shart emas. Joylashtirishdan oldin `~/.config/token/cf.js` da (yoki `CF_CONFIG` orqali yo'lni belgilab) `CF_ID` va `CF_TOKEN` ni eksport qiling:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers tahrirlash huquqiga ega API Token";
```

`./dist.js` ni ishga tushirgach, skript `.wasm` ni qayta kompilyatsiya qilib optimallashtiradi, `mooncf-upstream` va `mooncf-app` ni yuklab, `UPSTREAM` ga bog'laydi, ikkalasi uchun `workers.dev` subdomenlarini yoqadi, so'ngra onlayn manzillarda `onlineCases` tekshiruvini bajaradi.

#### Keng qo'llaniladigan buyruqlar

| Buyruq | Tavsif |
| --- | --- |
| `bun install` | Bog'liqliklarni o'rnatish (shu jumladan `workerd`) |
| `./build.js` | `.wasm` ni qurish, optimallashtirish va Brotli hajmini chiqarish |
| `./test.js` | Qurilish, statik imports va mahalliy integratsion testlarni ishga tushirish |
| `./dev.js` | Mahalliy `workerd` (`127.0.0.1:8787`) va TCP echo xizmatini (`127.0.0.1:19999`) ishga tushirish |
| `./dist.js` | Cloudflare'ga joylash va onlayn tekshiruvni ishga tushirish |
| `CF_TEST_TCP=1 ./dist.js` | Joylash va onlayn TCP tekshiruvini majburiy ishga tushirish |

## Besh. Keygi bosqich rejalari

Hozirgi loyiha `wasm-gc`, JS String Builtins, JSPI va `cloudflare:sockets` o'zaro ishlash usulini tasdiqladi. Keyingi rejalarda shu asosda imkoniyatlar mustaqil PostgreSQL va Redis mijoz kutubxonalariga kengaytiriladi:

1. **Bayt oqimi uzatish qatlami (`mooncf/socket`)**: Hozirgi bir martalik matnli so'rovni uzoq muddatli ulanishli ikkilik bayt oqimi (`Bytes` / `Uint8Array`) o'qish-yozish ko'prigiga aylantirish, `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` orqali yangilash hamda vaqt tugashi bilan ishlashni qo'llab-quvvatlash.
2. **Redis mijoz (`mooncf/redis`)**: To'liq MoonBit yordamida RESP2 / RESP3 oqimlarini tahlil qilish va kodlashni amalga oshirish, `AUTH` / `HELLO`, odatiy KV/Hash/List/ZSet buyruqlari, Pipeline hamda `MULTI` / `EXEC` ni qo'llab-quvvatlash.
3. **PostgreSQL mijoz (`mooncf/pg`)**: To'liq MoonBit yordamida Wire Protocol v3 ni amalga oshirish, jumladan `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 autentifikatsiyasi, Simple/Extended Query parametrlashtirilgan so'rovlari, tranzaksiyalar va odatiy tiplarni dekodlash.

## Olti. Manbalar

- [MoonBit rasmiy blogi: JS String Builtins qo'llab-quvvatlashi haqida](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit rasmiy hujjatlari](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC takliflari ombori](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins taklifi](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) taklifi](https://github.com/WebAssembly/js-promise-integration)
- [V8 rasmiy blogi: WebAssembly JSPI API taqdimoti](https://v8.dev/blog/jspi)
- [Cloudflare workerd ochiq kodli repozitoriyasi](https://github.com/cloudflare/workerd)
- [Cloudflare Workers hujjatlari: TCP soketlari (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers hujjatlari: Uyumlilik bayroqlari](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf onlayn namoyish manzili](https://mooncf-app.5kk.workers.dev/)
