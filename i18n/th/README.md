# mooncf

โปรเจกต์ปฏิบัติการขั้นต่ำของ MoonBit `wasm-gc` และ `workerd` แบบ standalone ปัจจุบันได้ทดสอบ HTTP routing, JS String Builtins แบบ zero-copy string, JSPI async `fetch` และการเชื่อมต่อ TCP ผ่าน `cloudflare:sockets` เรียบร้อยแล้ว หลังจากปรับปรุงประสิทธิภาพแล้ว ขนาด `.wasm` อยู่ที่ 4.0 KB (หลังบีบอัดด้วย Brotli เหลือ 1.8 KB)

บนฐานนี้ ขั้นตอนถัดไปของโปรเจกต์คือสร้าง native connection library สำหรับ PostgreSQL (Wire Protocol v3) และ Redis (RESP2 / RESP3) ให้ MoonBit `wasm-gc` ใช้งาน โดยอาศัย Cloudflare `connect()`

## หนึ่ง, พื้นหลัง

Cloudflare Workers และ runtime แบบ open-source อย่าง `workerd` ทำงานบน V8 Isolates ซึ่งมีข้อจำกัดเข้มงวดเรื่องขนาด bundle สคริปต์และเวลา cold start การนำภาษาที่ไม่ใช่ JavaScript มาใช้ในสภาพแวดล้อมนี้ อดีตมักติดขัดในสามเรื่องหลัก:

- **ขนาด runtime**: ภาษาที่มี garbage collection (เช่น Go) มักต้อง embed runtime และ GC ลงใน `.wasm` ด้วย ขนาดจึงมักอยู่ที่หลาย MB; Rust แม้จะเล็กกว่า แต่ใน business logic ต้องจัดการ ownership และ glue code ของ `wasm-bindgen`
- **ต้นทุน encode/decode สตริง**: Wasm แบบดั้งเดิมไม่มี string type ในตัว ทุกครั้งที่ JS กับ Wasm ส่ง string ให้กัน ต้องทำ UTF-8 / UTF-16 conversion และ memory copy ใน linear memory
- **การปรับตัวของ I/O แบบอะซิงโครนัส**: ตรรกะส่วนขอบ (edge logic) พึ่งพา `fetch` และการเชื่อมต่อเครือข่ายเป็นอย่างมาก Wasm แบบซิงโครนัสดั้งเดิมไม่สามารถรอ JS `Promise` ได้โดยตรง หากเปลี่ยนไปใช้การแทรกโค้ดของ Asyncify ก็จะทำให้ขนาดของผลลัพธ์เพิ่มขึ้นอีก

MoonBit ร่วมกับฟีเจอร์ WebAssembly สามอย่างช่วยแก้ปัญหาทั้งสามกลุ่มนี้พร้อมกัน:

- **WasmGC**: object layout และ garbage collection มอบให้ V8 engine ฝั่ง host ดูแลโดยตรง ไม่ต้อง embed runtime ไว้ใน `.wasm`
- **JS String Builtins**: ผ่าน `wasm:js-string` และ `wasm:js/string-constants` ทำให้ MoonBit `String` ตรงกับ JS string object ใน V8 โดยตรง สำเร็จการส่งพารามิเตอร์และค่ากลับแบบ zero-copy
- **JSPI (JavaScript Promise Integration)**: ผ่าน `WebAssembly.Suspending` และ `WebAssembly.promising` ให้ V8 suspend และ resume Wasm call stack ทำให้ MoonBit เรียก async API ของ host ด้วย syntax แบบ synchronous ปกติได้

`workerd` รุ่นแรก ๆ ตอนโหลด static `.wasm` module ยังไม่ได้ส่ง compilation options ที่ JS String Builtins ต้องการ ทำให้ module ที่มี `wasm:js-string` instantiate ไม่สำเร็จ `workerd` รุ่นใหม่ (version ที่ตรวจสอบในบทความ `workerd@1.20261216.1` / V8 `16.0.141.12`) เพิ่ม compatibility flag `wasm_esm_integration_builtins` พร้อม native JSPI ทำให้ combination นี้ทำงานได้ครบทั้ง local และ production

## สอง, เป้าหมาย

1. ให้ template โปรเจกต์ขั้นต่ำ MoonBit `wasm-gc` + `workerd` ที่สามารถแยกชิ้นส่วนและ reuse ได้ทันที
2. ตรวจสอบ zero-copy interop ของ `JS String Builtins` กับ ASCII, ภาษาจีน และ Emoji surrogate pairs
3. ตรวจสอบการ bridge async `fetch` และ outbound TCP connection ผ่าน `cloudflare:sockets` ด้วย JSPI
4. กำหนด parameter สำหรับ trim ขนาดของ `moon-wasm-opt`, local automated test และ Cloudflare API deployment script เพื่อเป็นฐานสำหรับการสร้าง PostgreSQL / Redis connection library ในอนาคต

## สาม, โครงสร้างและ toolchain

### ความสัมพันธ์การเรียกใช้

```mermaid
flowchart TD
    Client["HTTP Client (curl / เบราว์เซอร์)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP routing"]
        WasmJS["src/worker/wasm.js — JSPI wrapper (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"เรียกใช้ exported function"| WasmJS
        WasmJS <-->|"zero-copy String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspend/resume)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspend/resume)"| TcpJS
    end

    TcpJS -->|"connect() outbound TCP"| TcpSrv["TCP service (127.0.0.1:19999 / อินเทอร์เน็ต)"]
```

`index.js` ทำหน้าที่รับ request และ dispatch routing, `wasm.js` ทำหน้าที่ instantiate `.wasm` และ bridge async capability ด้วย JSPI ส่วนการประมวลผล string และการประกอบผลลัพธ์ทำงานอยู่ใน `_build/mooncf.wasm`

### รายการ directory

**ซอร์สโค้ด MoonBit (`src/`)**

- `src/moon.pkg`: การกำหนดค่า root package, ประกาศประเภท `foreign_library` และ link options ของ `wasm-gc`
- `src/app.mbt`: export `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` และ `moon.pkg`, string concatenation และการวิเคราะห์ Unicode
- `src/fetch/`: `fetch.mbt` และ `moon.pkg`, import `env.fetch` และคืนค่า response summary
- `src/tcp/`：`tcp.mbt` และ `moon.pkg` นำเข้า `env.tcp` และคืนค่าสรุปการตอบสนอง TCP

**ชั้น host ของ Worker（`src/worker/`）**

- `src/worker/index.js`：จุดเข้าของ `workerd` และการ route HTTP
- `src/worker/wasm.js`：สร้างอินสแตนซ์ wasm และห่อ `fetch` / `tcp` ด้วย JSPI
- `src/worker/tcp.js`：การอ่าน/เขียนผ่าน `connect()` ของ `cloudflare:sockets`
- `src/worker/upstream.js`：Worker ต้นแบบที่มีหน่วงเวลาด้วย `scheduler.wait()`

**การกำหนดค่าและสคริปต์（ไดเรกทอรีรากและ `lib/`）**

- `workerd.capnp`：การกำหนดค่า `workerd` แบบ standalone สำหรับใช้งานในเครื่อง
- `moon.mod`、`package.json`：รายการโมดูล MoonBit และ dependency ของ Bun
- `build.js` / `lib/build.js`：คอมไพล์ MoonBit บีบอัดด้วย `moon-wasm-opt` และสถิติขนาด Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：การตรวจสอบ static import และการทดสอบการผสานรวมกับ `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：เริ่มต้น `workerd` ในเครื่องและบริการ TCP echo
- `dist.js` / `lib/cloudflare.js`：อัปโหลด Worker ผ่าน Cloudflare API และตรวจสอบการทำงานบน production

### เวอร์ชัน toolchain

| เครื่องมือ | เวอร์ชัน |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## ส่วนที่ 4: ลงมือทำทีละขั้นตอน

### ขั้นตอนที่ 1: รันให้ได้ก่อน

หลังจากติดตั้ง dependency แล้ว ให้รัน `./test.js` เพื่อยืนยันว่า MoonBit, Bun และ `workerd` ในเครื่องทำงานร่วมกันได้ปกติ:

```sh
bun install
./test.js
```

หากการทดสอบผ่าน จะแสดงผลดังนี้:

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

หากต้องการส่งคำขอไปยังแต่ละ route ด้วยตนเอง สามารถรัน `./dev.js` เพื่อเริ่มต้นบริการในเครื่องได้ สคริปต์นี้จะ listen ทั้ง `127.0.0.1:8787`（HTTP）และ `127.0.0.1:19999`（TCP echo）:

```sh
./dev.js
```

จากนั้นสามารถใช้ `curl` เพื่อตรวจสอบ endpoint ได้:

```sh
# สถานะของ runtime, ฟังก์ชันที่ export และ JSPI support
curl http://127.0.0.1:8787/

# ส่งพารามิเตอร์ภาษาจีนเข้าไป แล้วรับสตริงทักทายกลับมา
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# การวิเคราะห์สตริงที่ผสม ASCII ภาษาจีน และอีโมจิ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# การส่ง-รับข้อความหลายบรรทัดผ่าน POST
curl -X POST --data-binary 'line1
สวัสดี 👋' http://127.0.0.1:8787/echo

# การเรียกอินเทอร์เฟซหน่วงเวลาของ upstream แบบอะซิงโครนัสผ่าน JSPI
curl 'http://127.0.0.1:8787/fetch'

# การเรียกใช้บริการ TCP echo ท้องถิ่นที่พอร์ต 19999 ผ่าน JSPI และ connect()
curl 'http://127.0.0.1:8787/tcp'

# การส่งคำขอ HTTP/1.0 ดิบไปยัง example.com:80 ผ่าน TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

โค้ดของคลังก็ได้ปรับใช้ที่ <https://mooncf-app.5kk.workers.dev/> แล้ว เพียงเปลี่ยน `http://127.0.0.1:8787` ในคำสั่งข้างต้นเป็นที่อยู่ออนไลน์ก็จะสามารถเข้าถึงได้โดยตรง (ข้อจำกัดของ TCP ออนไลน์ดูขั้นตอนที่ 4)

### ขั้นตอนที่ 2: การคัดลอกสตริงเป็นศูนย์ (JS String Builtins)

เมื่อไม่มี JS String Builtins การแลกเปลี่ยนสตริงระหว่าง JS กับ Wasm จำเป็นต้องผ่านการแปลงรหัสและการคัดลอกในหน่วยความจำเชิงเส้น หลังเปิดใช้งานคุณสมบัตินี้แล้ว `String` ของ MoonBit จะชี้โดยตรงไปยังอ้างอิงสตริง JS แบบเนทีฟของ V8 ทำให้การส่งพารามิเตอร์ การคืนค่า และการเชื่อมต่อสตริงของฟังก์ชันไม่จำเป็นต้องคัดลอกหน่วยความจำเชิงเส้นอีกต่อไป

ไฟล์กำหนดค่าของแพ็กเกจราก `src/moon.pkg` มีดังนี้:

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

`foreign_library` ระบุว่าแพ็กเกจรากจะถูกคอมไพล์เป็นโมดูลไลบรารีสำหรับให้โฮสต์เรียกใช้ แพ็กเกจย่อย `src/text/moon.pkg`, `src/fetch/moon.pkg` และ `src/tcp/moon.pkg` ถูกประกาศเป็น `pkgtype(kind: "library")` และตั้งค่าตัวเลือกการลิงก์ `wasm-gc` เหมือนกัน

`src/app.mbt` ใช้ `#export_name(...)` เพื่อส่งออกฟังก์ชันจุดเริ่มต้น ส่วน `src/text/text.mbt` ใช้เมธอดสตริงมาตรฐานโดยตรง:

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

เมื่อส่ง `"Hello 世界 👋"` เข้าไป `/analyze` จะคืนค่า `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` อีโมจิ `👋` ใช้โค้ดยูนิต UTF-16 จำนวน 2 หน่วย ดังนั้น `length()` จึงเท่ากับ `11` ส่วน `char_length()` ที่นับตามโค้ดพอยต์ Unicode เท่ากับ `10` และ `rev()` ก็จะไม่ทำลายคู่ซอร์เรเกต

ฝั่งโฮสต์ต้องเปิดแฟล็กความเข้ากันได้ภายใน `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

หากไม่มีแฟล็กนี้ `workerd` จะถือว่า `wasm:js-string` เป็นการค้นหา import ทั่วไป ส่งผลให้การจัดสร้างอินสแตนซ์ล้มเหลว

ใช้ `lib/wasm.js` พาร์ส `_build/mooncf.wasm` จะเห็น import สแตติกทั้งหมด:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: โกลบอลค่าคงที่สตริง 18 ตัว
```

ส่วนเมื่อเข้าถึง `GET /` ในรันไทม์ของ `workerd` นั้น `WebAssembly.Module.imports()` จะคืนค่าเพียง `env` เท่านั้น เนื่องจาก builtins และค่าคงที่สตริงถูกจัดหาโดยตรงโดย embedder แล้ว

### ขั้นตอนที่ 3: `fetch` แบบอะซิงโครนัส (JSPI)

`moonbitlang/core/async` ยังไม่มีการ implement event loop สำหรับ `wasm-gc` การเรียก `@async.sleep` โดยตรงจะรายงาน `sleep() is unimplemented on WASM backend` โปรเจกต์นี้ใช้ JSPI เพื่อเชื่อมต่อ I/O แบบอะซิงโครนัส: ฝั่ง MoonBit ยังคงเขียนฟังก์ชันแบบซิงโครนัส และในระหว่างที่รอ V8 จะหยุดชั่วคราวและฟื้นฟู call stack ของ Wasm

ขั้นแรก ให้ประกาศฟังก์ชันนำเข้าของโฮสต์ `env.fetch` ใน `src/fetch/fetch.mbt` ตามลายเซ็นซิงโครนัส:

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

จากนั้นใน `src/worker/wasm.js` ให้ห่อหุ้มด้วย JSPI ทั้งสองด้าน: การนำเข้าแบบอะซิงโครนัสให้ห่อหุ้มด้วย `WebAssembly.Suspending` ส่วนจุดเข้าแบบอะซิงโครนัสให้ส่งออกด้วย `WebAssembly.promising` เป็นฟังก์ชันที่คืนค่า `Promise`:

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

เพื่อตรวจสอบกระบวนการหยุดชะงักและฟื้นคืน `src/worker/upstream.js` ใช้ `await scheduler.wait(ms)` เพื่อสร้างการหน่วงเวลาแบบอะซิงโครนัสที่แท้จริง:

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

เมื่อมีการร้องขอ `/fetch?path=/delay?ms=300&text=...` V8 จะเข้าสู่ Wasm ผ่าน `fetchSummary` และเรียกใช้ `host_fetch` ซึ่งจับคู่กับการนำเข้า `Suspending` แล้วหยุดชะงักเฟรมสแต็กปัจจุบัน; เมื่อ `upstream.js` ตอบกลับมา V8 จะฟื้นคืนเฟรมสแต็กและดำเนินการต่อใน `summarize` จนในที่สุด fulfill `Promise`.

### ขั้นตอนที่ 4: TCP ระดับเนทีฟ (`cloudflare:sockets`)

TCP ขาออกใช้กลไก JSPI ชุดเดียวกัน `src/tcp/tcp.mbt` ประกาศการนำเข้า `host_tcp` และดึง 64 อักขระแรกกลับมาเป็นข้อมูลสรุป:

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

`src/worker/tcp.js` เรียกใช้ `connect()` ของ Cloudflare Workers เพื่อสร้างการเชื่อมต่อและอ่าน/เขียนข้อมูลสตรีม โดยมีขีดจำกัดการอ่านต่อครั้งคือ `MAX_BYTES = 65536` และปิดซ็อกเก็ตในบล็อก `finally` เมื่อสิ้นสุด:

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

`src/worker/wasm.js` เพิ่ม `try/catch` ให้กับ `tcpExchange` เมื่อพบความผิดปกติในการเชื่อมต่อจะคืนค่า `"TCP_ERROR: <ข้อมูลความผิดพลาด>"` กลับไปยัง MoonBit.

การทำงานของ `workerd` ในเครื่องต้องอนุญาตให้เข้าถึง loopback และเครือข่าย `workerd.capnp` กำหนดค่าบริการ `internet` ดังนี้:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

`lib/tcp-server.js` ที่ทำงานคู่กันจะรับฟังที่ `127.0.0.1:19999` เมื่อได้รับข้อมูลจะเขียนกลับ `"echo:" + payload` แล้วปิดการเชื่อมต่อ การทดสอบ `/tcp` บน `workerd` แบบแยกในเครื่องผ่านทั้งหมด; บัญชีทดสอบปัจจุบันเมื่อเรียก `connect()` บน Cloudflare ฝั่ง production จะคืนค่า `TCP_ERROR: proxy request failed` ดังนั้น `./dist.js` จึงข้ามการตรวจสอบ TCP ฝั่ง production โดยค่าเริ่มต้น สามารถบังคับรันได้โดย `CF_TEST_TCP=1 ./dist.js`。

### ขั้นที่ 5: การลดขนาดไฟล์ (`moon-wasm-opt`)

`lib/build.js` เรียกใช้ `moon-wasm-opt` (Binaryen 125) ที่มากับเครื่องมือ MoonBit เพื่อทำ optimization รอบสองหลัง compile แบบ `release` แล้ว:

| ขั้น | ขนาด |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (ลด 2.2 KB ลดลง 35.9%) |
| หลังบีบอัดด้วย Brotli | `1.8 KB` |

คำสั่งที่ใช้มีดังนี้:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

บทบาทของพารามิเตอร์แบ่งออกเป็นสามกลุ่ม:

- `--enable-gc --enable-reference-types --enable-multivalue`: เปิดใช้งาน WasmGC, reference types และ multi-value
- `-O4 --converge`: เพิ่มประสิทธิภาพในระดับสูงสุดและวนซ้ำจนกว่าขนาดจะหยุดเปลี่ยนแปลง
- `--strip-debug --strip-producers --strip-target-features`: ลบข้อมูลดีบักและส่วนเมทาดาท้ายที่ไม่จำเป็นต่อ runtime

มี 2 กลุ่มของ pass ที่ไม่สามารถเปิดใช้งาน: `--gto` / `--remove-unused-types` / `--type-merging` ต้องใช้สมมติฐาน `--closed-world` ซึ่งจะทำลายโมดูลไลบรารีที่มี `imports` จาก host ส่วน `--minify-imports` จะเขียนชื่อนำเข้าใหม่ ทำให้ละเมิดข้อตกลงการผูกโมดูลและ built-in ของ `workerd`

### ขั้นที่ 6: การกำหนดเส้นทาง การทดสอบ และการ deploy

#### HTTP Routes

| วิธี | เส้นทาง | คำอธิบาย |
| --- | --- | --- |
| `GET` | `/` | ข้อมูล runtime, wasm exports และความสามารถที่รองรับ JSPI |
| `GET` | `/hello?name=World` | ส่งสตริงเข้า MoonBit เพื่อประกอบคำทักทายแล้วคืนค่ากลับ |
| `GET` | `/analyze?text=Hello%20世界%20👋` | ความยาว UTF-16, จำนวน code point, ตัวอักษรแรก, 3 ตัวอักษรแรก และผลกลับหลัง |
| `POST` | `/echo` | ส่งสตริง body กลับมา (วิธีที่ไม่ใช่ POST จะคืนค่า `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit เรียกใช้ `UPSTREAM.fetch` ผ่าน JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit เรียกใช้ `cloudflare:sockets` ผ่าน JSPI |
| อื่น ๆ | เส้นทางอื่น | คืนค่า `404` `{ error: "not_found" }` |

#### การทดสอบอัตโนมัติและการ deploy

`./test.js` ทำการตรวจสอบ 3 ขั้นตอนตามลำดับ: build และยืนยันการลดขนาด, ตรวจสอบ statically ว่า `wasm:js-string` export 5 รายการและค่าคงที่ `wasm:js/string-constants` ถูกต้อง, ยก `workerd` และบริการ TCP echo ในเครื่องขึ้นมาเพื่อรันเคส HTTP/JSPI/TCP ทั้งหมดใน `lib/cases.js`

การ deploy ฝั่ง production ทำโดย `./dist.js` และ `lib/cloudflare.js` เรียกใช้ Cloudflare Workers REST API v4 โดยตรง ไม่ต้องติดตั้ง `wrangler` ก่อน deploy ให้ export `CF_ID` และ `CF_TOKEN` ใน `~/.config/token/cf.js` (หรือกำหนดเส้นทางผ่าน `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token ที่มีสิทธิ์แก้ไข Workers";
```

เมื่อรัน `./dist.js` เสร็จแล้ว สคริปต์จะคอมไพล์และปรับปรุง `.wasm` ใหม่ อัปโหลด `mooncf-upstream` กับ `mooncf-app` แล้วผูก `UPSTREAM` เปิดซับโดเมน `workers.dev` ของทั้งสอง จากนั้นรันการตรวจสอบ `onlineCases` กับที่อยู่ออนไลน์

#### คำสั่งที่ใช้บ่อย

| คำสั่ง | คำอธิบาย |
| --- | --- |
| `bun install` | ติดตั้ง dependencies (รวม `workerd`) |
| `./build.js` | build, optimize และแสดงขนาด `.wasm` กับ Brotli |
| `./test.js` | รัน build, static imports และ local integration tests |
| `./dev.js` | เริ่ม `workerd` ในเครื่อง (`127.0.0.1:8787`) และ TCP echo service (`127.0.0.1:19999`) |
| `./dist.js` | ปล่อยงานขึ้น Cloudflare และรันการตรวจสอบออนไลน์ |
| `CF_TEST_TCP=1 ./dist.js` | ปล่อยงานและบังคับรันการตรวจสอบ TCP ออนไลน์ |

## 5. แผนถัดไป

โปรเจกต์ปัจจุบันได้ยืนยันแล้วว่า `wasm-gc`, JS String Builtins, JSPI และ `cloudflare:sockets` ทำงานร่วมกันได้อย่างไร แผนถัดไปคือการขยายความสามารถเป็น PostgreSQL และ Redis client library แยก:

1. **ชั้น byte stream transfer (`mooncf/socket`)**: แปลงจาก text request เดี่ยวครั้งเดียวเป็น long-lived binary byte stream (`Bytes` / `Uint8Array`) สำหรับอ่าน-เขียน รองรับ `secureTransport: "off" | "on" | "starttls"`, การ upgrade ผ่าน `socket.startTls()` และการจัดการ timeout
2. **Redis client (`mooncf/redis`)**: เขียนด้วย MoonBit ล้วน เพื่อ streaming parse และ encode สำหรับ RESP2 / RESP3 รองรับ `AUTH` / `HELLO`, คำสั่ง KV/Hash/List/ZSet ที่นิยม, Pipeline และ `MULTI` / `EXEC`
3. **PostgreSQL client (`mooncf/pg`)**: เขียนด้วย MoonBit ล้วน เพื่อ Wire Protocol v3 รวมถึง `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 authentication, Simple/Extended Query parameterized queries, transactions และการ decode type ที่นิยม

## 6. เอกสารอ้างอิง

- [บล็อก MoonBit ทางการ: อธิบายการรองรับ JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [เอกสาร MoonBit ทางการ](https://docs.moonbitlang.com/en/latest/index.html)
- [คลังโค้ด WebAssembly GC proposal](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins proposal](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) proposal](https://github.com/WebAssembly/js-promise-integration)
- [บล็อก V8 ทางการ: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [คลังโค้ดเปิด Cloudflare workerd](https://github.com/cloudflare/workerd)
- [เอกสาร Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [เอกสาร Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [ที่อยู่เดโมออนไลน์ของ mooncf](https://mooncf-app.5kk.workers.dev/)
