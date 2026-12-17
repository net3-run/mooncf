# mooncf

ໂຄງການປຶກສານ້ອຍສຸດ ສຳລັບ MoonBit `wasm-gc` ແລະ `workerd` ແຍກ. ຕອນນີ້ໄດ້ທົດລອງເປັນສຳເລັດແລ້ວ: HTTP routing, ຄວາມສາມາດຕ່າງ string JS String Builtins ໂດຍບໍ່ຕ້ອງສຳເນົາ, `fetch` ແບບ async ຜ່ານ JSPI ແລະ ການເຊື່ອມ TCP ຜ່ານ `cloudflare:sockets`. ຫຼັງຈາກປັບປຸງແລ້ວ, ຂະໜາດ `.wasm` ແມ່ນ 4.0 KB (ຫຼັງຈາກນີບອກຫຼຸດດ້ວຍ Brotli ເຫຼືອ 1.8 KB).

ຕໍ່ຈາກຂະໜາດນີ້, ຜັງກະດານຕໍ່ໄປຂອງໂຄງການແມ່ນຈະຊຶມມໍປະເພດເຊື່ອມຕໍ່ PostgreSQL (Wire Protocol v3) ແລະ Redis (RESP2 / RESP3) ທີ່ໃຊ້ໂດຍ MoonBit `wasm-gc` ຜ່ານ Cloudflare `connect()`.

## ອີ່ງ, ບົດບາດ

Cloudflare Workers ແລະ ລະບົບ runtime ເປີດມາ `workerd` ໃຊ້ງານຢູ່ເທິງ V8 Isolates, ມີຂໍ້ຈຳກັດທີ່ແຄບແຮງຕໍ່ຂະໜາດ code package ແລະ ເວລາເປີດງານ. ໃນສະພາບແວດລ້ານເຫຼົ່ານີ້, ການນຳໃຊ້ພາສາອື່ນທີ່ບໍ່ແມ່ນ JavaScript ກາຍຮຽບມີຈຸດດຶງດຶງຫຼາຍ:

- **ຂະໜາດ runtime**: ພາສາທີ່ມີ garbage collection (ເຊັ່ນ Go) ສະເໝີແມ່ນຕ້ອງນຳ runtime ແລະ GC ຕື່ມໃສ່ `.wasm` ໃນເວລາສຳເຣີນ, ຂະໜາດສະເໝີໄປຫາຫຼາຍ MB; Rust ຂະໜາດນ້ອຍກວ່າ, ແຕ່ໃນ logic ທຳມະດາຕ້ອງດູເປັນເອກະສານ ownership ແລະ `wasm-bindgen` glue code.
- **ເວລາສຳເຣີນ encoding ຂອງ string**: Wasm ທຳມະດາບໍ່ມີປະເພດ string ເດີມ, ທຸກຄັ້ງທີ່ JS ແລະ Wasm ຕ່າງ string ກັນຕ້ອງດຳເນີນ UTF-8 / UTF-16 conversion ແລະ ການສຳເນົາໂຕເມມໍຣີໃນ linear memory.
- **ການປັບກາຍ async I/O**: ຄວາມຕ້ອງການທີ່ບໍ່ມີໄປຢູ່ເບື້ອງຕ່າງປະເພນີມີເຊັ່ນ `fetch` ແລະ ການເຊື່ອມຕໍ່, Wasm ທຳມະດາແບບ sync ບໍ່ສາມາດ await JS `Promise` ໄດ້ໂດຍກົງ, ຖ້າໃຊ້ Asyncify instrumentation ກໍຈະເຮັດໃຫ້ຂະໜາດຜົນທີ່ເກີດຈາກມັນໃຫຍຂຶ້ນ.

MoonBit ພ້ອມກັບເນື້ອຫາ WebAssembly ສາມຢ່າງ ໄດ້ແກ້ໂຈດຂໍ້ຈຳກັດທັງສາມແບບນີ້:

- **WasmGC**: ການຈັດວາງ object ແລະ garbage collection ໄດ້ຖືກຖຽວແບບນັ້ນໄປໃຫ້ V8 engine ທີ່ເປັນ host, ບໍ່ຕ້ອງນຳ runtime ຕື່ມໃສ່ `.wasm`.
- **JS String Builtins**: ຜ່ານ `wasm:js-string` ແລະ `wasm:js/string-constants`, ເຮັດໃຫ້ MoonBit `String` ເຊື່ອມກັບ JS string object ໃນ V8 ໂດຍກົງ, ເຮັດໃຫ້ສາມາດຕ່າງ parameter ແລະ ຄຳຕອບໂດຍບໍ່ຕ້ອງສຳເນົາ.
- **JSPI (JavaScript Promise Integration)**: ຜ່ານ `WebAssembly.Suspending` ແລະ `WebAssembly.promising`, V8 ຈະ suspend ແລະ resume ສະຕັກການເອີ້ນ Wasm, ເຮັດໃຫ້ MoonBit ສາມາດຮຽນ async API ຂອງ host ໂດຍໃຊ້ syntax sync ທຳມະດາ.

ຕອນເລີ່ມຕົ້ນ, `workerd` ໃນເວລາໂຫຼດ `.wasm` static module ບໍ່ໄດ້ຖືກຕ່າງ compile options ທີ່ JS String Builtins ຕ້ອງການ, ເຮັດໃຫ້ module ທີ່ມີ `wasm:js-string` ບໍ່ສາມາດ instance ໄດ້. ເວີຊັນໃໝ່ຂອງ `workerd` (ເວີຊັນທີ່ໄດ້ທົດລອງໃນບົດນີ້ `workerd@1.20261216.1` / V8 `16.0.141.12`) ໄດ້ເພີ່ມ compatibility flag `wasm_esm_integration_builtins`, ນອກຈາກນີ້ຍັງມີ JSPI ເປັນ native, ເຮັດໃຫ້ຮຸ່ມນີ້ສາມາດແມ່ນເບື້ອງຕ່າງປະເພນີໃນ local ແລະ production ໄດ້.

## ລາຍເດັ່ນ, ເປົ້າໝາຍ

1. ໃຫ້ເປັນໂຄງການ template ນ້ອຍສຸດຂອງ MoonBit `wasm-gc` + `workerd` ທີ່ສາມາດຍຶກກະທູ້ ແລະ ໃຊ້ໃນໄວໆໄດ້.
2. ທົດລອງ `JS String Builtins` ໃນ ASCII, ສັດສະຕຣິງ ແລະ Emoji surrogate pair ທີ່ສາມາດຕ່າງກັນໄດ້ໂດຍບໍ່ຕ້ອງສຳເນົາ.
3. ທົດລອງການ bridge async `fetch` ແລະ outbound TCP ຜ່ານ `cloudflare:sockets` ຜ່ານ JSPI.
4. ໃຫ້ແປ້ນ parameters ສຳລັບ `moon-wasm-opt` ສຳລັບຫຼຸດຂະໜາດ, automated tests ໃນ local ແລະ ແປ້ນ script ສຳລັບ deploy ຜ່ານ Cloudflare API, ເພື່ອກະກຽມພື້ນຖານສຳລັບການຊຶມມໍ connection library ຂອງ PostgreSQL / Redis ໃນໄວໆນີ້.

## ລາຍກ່ອນ, ໂຄງສ້າງ ແລະ ເສັ້ນທາງເຄື່ອງມື

### ເສັ້ນທາງການເອີ້ນ

```mermaid
flowchart TD
    Client["HTTP Client (curl / ໂຕເບີບໍ່)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP routing"]
        WasmJS["src/worker/wasm.js — JSPI ວາງ (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"ເອີ້ນ function ທີ່ export"| WasmJS
        WasmJS <-->|"String ບໍ່ຕ້ອງສຳເນົາ (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspend/resume)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspend/resume)"| TcpJS
    end

    TcpJS -->|"connect() outbound TCP"| TcpSrv["TCP service (127.0.0.1:19999 / ຂັ້ນທາງປະເພນີ)"]
```

`index.js` ບໍ່ຈະຖືກຕ່າງເອກະສານ ແລະ ກຳນົດ routing, `wasm.js` ບໍ່ຈະຖືກ instance `.wasm` ແລະ ໃຊ້ JSPI ຫຼັກ async capability, ການປັບ string ແລະ ການກະກຽມຜົນລັບຈະແມ່ນເບື້ອງຕ່າງປະເພນີໃນ `_build/mooncf.wasm`.

### ສະຖິດຕາຕະລາງ

**MoonBit source code (`src/`)**

- `src/moon.pkg`: ຕັ້ງການ package root, ຖືກຕ່າງ `foreign_library` ປະເພດ ແລະ `wasm-gc` link options
- `src/app.mbt`: export `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` ແລະ `moon.pkg`, ການເຊື່ອມ string ແລະ ການວິເຄາະ Unicode
- `src/fetch/`: `fetch.mbt` ແລະ `moon.pkg`, import `env.fetch` ແລະ ກັບຄືນ response summary
- `src/tcp/`: `tcp.mbt` ແລະ `moon.pkg`, ນຳເຂົ້າ `env.tcp` ແລະ ສົ່ງຄືນສະຫຼຸບການຕອບກັບຂອງ TCP

**ຊັ້ນຮູບເກົາ Worker (`src/worker/`)**

- `src/worker/index.js`: ຈຸດເລີ່ມຕົ້ນຂອງ `workerd` ແລະ ເສັ້ນທາງ HTTP
- `src/worker/wasm.js`: ສ້າງ instance ຂອງ wasm ແລະ ໃຊ້ JSPI ຫໍ່ `fetch` / `tcp`
- `src/worker/tcp.js`: ການຈັດການອ່ານ/ຂຽນຂອງ `connect()` ໃນ `cloudflare:sockets`
- `src/worker/upstream.js`: Worker ດ້ານ upstream ທີ່ມີການລໍຖ້າດ້ວຍ `scheduler.wait()`

**ການຕັ້ງຄ່າ ແລະ ສະຄຣິບ (ໄຟລ໌ root ແລະ `lib/`)**

- `workerd.capnp`: ການຕັ້ງຄ່າ `workerd` ແບບເອກະລາດສຳລັບທ້ອງຖິ່ນ
- `moon.mod`, `package.json`: ລາຍການໂມດູນ MoonBit ແລະ ຄວາມຂຶ້ນກັບຂອງ Bun
- `build.js` / `lib/build.js`: ການ compile MoonBit, ການບີບອັດດ້ວຍ `moon-wasm-opt` ແລະ ການນັບໄຂຂະໜາດ Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: ການກວດສອບ static imports ແລະ ການທົດສອບການລວມເຂົ້າກັບ `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: ການເລີ່ມ `workerd` ແບບທ້ອງຖິ່ນ ແລະ ບໍລິການ TCP echo
- `dist.js` / `lib/cloudflare.js`: ການອັບໂຫຼດ Worker ຜ່ານ Cloudflare API ແລະ ການກວດສອບອອນລາຍ

### ເວີຊັນຂອງ toolchain

| ເຄື່ອງມື | ເວີຊັນ |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## ສີ່, ລົງມືເຮັດທຽບເທັນ

### ຂັ້ນຕອນທີ 1: ເຮັດໃຫ້ເຮັດວຽກກ່ອນ

ຫຼັງຈາກຕິດຕັ້ງຄວາມຂຶ້ນກັບແລ້ວ ໃຫ້ເຮັດການເຮັດວຽກ `./test.js` ເພື່ອກວດສອບວ່າ MoonBit, Bun ແລະ `workerd` ໃນເຄື່ອງສາມາດເຮັດວຽກຮ່ວມກັນໄດ້ເປັນປົກກະຕິ:

```sh
bun install
./test.js
```

ຫຼັງຈາກການທົດສອບຜ່ານ ຜົນທີ່ອອກມາຈະເປັນດັ່ງນີ້:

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

ຖ້າຕ້ອງການສົ່ງຄຳຖາມໄປຫາເສັ້ນທາງຕ່າງໆດ້ວຍຕົນເອງ, ສາມາດເຮັດການເຮັດວຽກ `./dev.js` ເພື່ອເລີ່ມບໍລິການທ້ອງຖິ່ນ. ສະຄຣິບນີ້ຈະຟັງຢູ່ທັງ `127.0.0.1:8787` (HTTP) ແລະ `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

ຈາກນັ້ນສາມາດໃຊ້ `curl` ເພື່ອກວດສອບ API:

```sh
# ສະຖານະຂອງ runtime, ຟັງຊັນທີ່ສົ່ງອອກ ແລະ ການສະໜັບສະໜູນ JSPI
curl http://127.0.0.1:8787/

# ສົ່ງພາລາມິເຕີພາສາຈີນເຂົ້າໄປ, ສົ່ງຄືນສາຍຕົວອັກສອນທັກທາຍ
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ການວິເຄາະສາຍຕົວອັກສອນທີ່ປະສົມປະສານ ASCII, ພາສາຈີນ ແລະ Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# ສົ່ງຂໍ້ຄວາມຫຼາຍບັນທັດໄປ-ມາຜ່ານ POST
curl -X POST --data-binary 'line1
ສະບາຍດີ 👋' http://127.0.0.1:8787/echo

# ສົ່ງຄຳຖາມໄປຫາເສັ້ນທາງ upstream ທີ່ມີການລໍຖ້າຜ່ານ JSPI
curl 'http://127.0.0.1:8787/fetch'

# ສົ່ງຄຳຖາມໄປຫາບໍລິການ TCP echo ຢູ່ພອດ 19999 ຂອງທ້ອງຖິ່ນຜ່ານ JSPI ແລະ connect()
curl 'http://127.0.0.1:8787/tcp'

# ສົ່ງຄຳຖາມ HTTP/1.0 ແບບດັ້ງເດີມໄປຫາ example.com:80 ຜ່ານ TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

ລະຫັດຂອງ repository ກໍໄດ້ຖືກ deploy ໄປຍັງ <https://mooncf-app.5kk.workers.dev/> ແລ້ວ, ພຽງແຕ່ປ່ຽນ `http://127.0.0.1:8787` ໃນຄຳສັ່ງຂ້າງເທິງເປັນທີ່ຢູ່ອອນລາຍກໍສາມາດເຂົ້າເຖິງໄດ້ໂດຍກົງ (ຂໍ້ຈຳກັດຂອງ TCP ແບບອອນລາຍເບິ່ງໄດ້ໃນຂັ້ນຕອນທີ 4).

### ຂັ້ນຕອນທີ 2: ການແລກປ່ຽນສາຍຕົວອັກສອນແບບ zero-copy (JS String Builtins)

ເມື່ອບໍ່ມີ JS String Builtins, ການແລກປ່ຽນສາຍຕົວອັກສອນລະຫວ່າງ JS ແລະ Wasm ຈະຕ້ອງຜ່ານການ encode/decode ແລະ ການກັອບປີຈາກ linear memory. ເມື່ອເປີດໃຊ້ຄຸນສົມບັດນີ້, `String` ຂອງ MoonBit ຈະໄດ້ກົງກັບການອ້າງອີງສາຍຕົວອັກສອນ native ຂອງ V8 ໂດຍກົງ, ເຮັດໃຫ້ການສົ່ງພາລາມິເຕີ, ການສົ່ງຄືນ ແລະ ການຕໍ່ສາຍຕົວອັກສອນຂອງຟັງຊັນບໍ່ຈຳເປັນຕ້ອງກັອບປີ linear memory ອີກຕໍ່ໄປ.

ໄຟລ໌ການຕັ້ງຄ່າຂອງ root package `src/moon.pkg` ເປັນດັ່ງນີ້:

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

`foreign_library` ໝາຍເຖິງການ compile root package ໃຫ້ເປັນໂມດູນຫ້ອງສະໝຸດທີ່ຮູບເກົາສາມາດເອີ້ນໃຊ້ໄດ້. ຊັບພາກ `src/text/moon.pkg`, `src/fetch/moon.pkg` ແລະ `src/tcp/moon.pkg` ຖືກກຳນົດເປັນ `pkgtype(kind: "library")` ແລະ ຕັ້ງຄ່າຕົວເລືອກການ link `wasm-gc` ໃຫ້ຄືກັນ.

`src/app.mbt` ໃຊ້ `#export_name(...)` ເພື່ອສົ່ງອອກຟັງຊັນເລີ່ມຕົ້ນ, ສ່ວນ `src/text/text.mbt` ໃຊ້ວິທີການສາຍຕົວອັກສອນມາດຕະຖານໂດຍກົງ:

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

ເມື່ອສົ່ງ `"Hello 世界 👋"` ເຂົ້າໄປ, `/analyze` ຈະສົ່ງຄືນ `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` ໃຊ້ 2 UTF-16 code unit, ດັ່ງນັ້ນ `length()` ຈຶ່ງເປັນ `11`, ສ່ວນ `char_length()` ທີ່ນັບຕາມ Unicode code point ເປັນ `10`, ແລະ `rev()` ກໍຈະບໍ່ທຳລາຍ surrogate pair.

ຝ່າຍຮູບເກົາຈຳເປັນຕ້ອງເປີດໄຟລ໌ສັນຍານສອດຄ່ອງກັນໃນ `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

ຖ້າຂາດໄຟລ໌ສັນຍານນີ້, `workerd` ຈະຖືວ່າ `wasm:js-string` ເປັນ import ທຳມະດາ ແລະ ຊອກຫາ, ເຮັດໃຫ້ການສ້າງ instance ລົ້ມເຫຼ

ໃຊ້ `lib/wasm.js` ເພື່ອວິເຄາະ `_build/mooncf.wasm` ກໍ່ຈະເຫັນ static imports ທັງໝົດ:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: ມີ string constant global 18 ຕົວ
```

ແຕ່ເມື່ອເຂົ້າເຖິງ `GET /` ໃນ runtime `workerd`, `WebAssembly.Module.imports()` ຈະຄືນຄ່າພຽງ `env` ເທົ່ານັ້ນ, ເພາະວ່າ builtins ແລະ string constants ໄດ້ຖືກສະໜອງໂດຍ embedder ໂດຍກົງແລ້ວ.

### ຂັ້ນຕອນທີ 3: `fetch` ແບບ async (JSPI)

`moonbitlang/core/async` ປັດຈຸບັນຍັງບໍ່ມີ event loop implementation ສຳລັບ `wasm-gc`, ການເອີ້ນ `@async.sleep` ໂດຍກົງຈະຂຶ້ນຂໍ້ຄວາມ `sleep() is unimplemented on WASM backend`. ໂຄງການນີ້ຈຶ່ງໃຊ້ JSPI ເພື່ອເຊື່ອມຕໍ່ async I/O: ທາງ MoonBit ຍັງຄົງຂຽນຟັງຊັນແບບ synchronous, ໃນລະຫວ່າງລໍຖ້າ V8 ຈະ suspend ແລະ resume Wasm call stack.

ແຕ່ກ່ອນ ໃນ `src/fetch/fetch.mbt` ລະບຸຟັງຊັນ import ຂອງ host ຕາມສາມາດສິ້ນຄິບ: `env.fetch`:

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

ຕໍ່ໄປໃນ `src/worker/wasm.js` ກໍານົດຊຸດ JSPI ທັງສອງຂ້າງໃຫ້ຄົບຖ້ວນ: ໂທລິນ import ແບບ asynchronous ແປ້ມດ້ວຍ `WebAssembly.Suspending`, ຈຸດເຂົ້າ asynchronous ແປ້ມດ້ວຍ `WebAssembly.promising` ແລະ export ເປັນຟັງຊັນທີ່ກັບຄືນ `Promise`:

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

ເພື່ອກວດສອບຂະບວນການ suspend ແລະ resume, `src/worker/upstream.js` ໃຊ້ `await scheduler.wait(ms)` ເພື່ອສ້າງຄວາມຊ້າງ asynchronous ທີ່ຈິງ:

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

ເມື່ອຂໍຮ້ອງ `/fetch?path=/delay?ms=300&text=...`, V8 ເຂົ້າສູ່ Wasm ຜ່ານ `fetchSummary`, ວິທະຍາກັບ `host_fetch` ລົດ import `Suspending` ແລ້ວ suspend ເຟຣມສະຕັກປັດຈຸບັນ; ຫຼັງຈາກ `upstream.js` ກັບຄືນຄວາມຕອບ, V8 ຮັບຮອງສະຕັກສືບຕໍ່ແກ້ `summarize` ແລ້ວກ້າໜ່າງ `Promise` ໃສ່.

### ຂັ້ນຕັນທີ 4: TCP ຕົ້ນທາງ (`cloudflare:sockets`)

TCP ອອກນອກໃຊ້ກົນໄກ JSPI ເຊັ່ນເກົ່າ. `src/tcp/tcp.mbt` ລະບຸ import `host_tcp`, ແລະ ຕັດລາຍກຳນົດຄືນສາລະພັນ 64 ຕົວອັກສອນທໍາອິດ:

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

`src/worker/tcp.js` ກະທັດ `connect()` ຂອງ Cloudflare Workers ເພື່ອສ້າງການເຊື່ອມຕໍ່ ແລະ ຂຽນ/ອ່ານ ສູດຂໍ້ມູນ, ຂີດຄວາມຫຼາຍຄັ້ງອ່ານໜຶ່ງແມ່ນ `MAX_BYTES = 65536`, ສິ້ນສຸດໃນ `finally` ປິດ socket:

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

`src/worker/wasm.js` ໃສ່ `try/catch` ໃຫ້ `tcpExchange`, ເມື່ອພົບບັນຫາເຊື່ອມຕໍ່ ຈະກັບຄືນ `"TCP_ERROR: <ຂໍ້ມູນເກນບັນຫາ>"` ໃຫ້ MoonBit.

ການ run ທ້ອງຕ້ອງອະນຸຍາດ `workerd` ເຂົ້າເຖິງ local loopback ແລະ ງົງ. ຕັ້ງຄ່າ `workerd.capnp` ມີ ສໍາເຮືອ `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

ສ່ວນ `lib/tcp-server.js` ລັງໄຊ `127.0.0.1:19999`, ຫຼັງຈາກຮັບຂໍ້ມູນ ຈະຂຽນຄືນ `"echo:" + payload` ແລ້ວປິດການເຊື່ອມຕໍ່. ທ້ອງ `workerd` ເດັດດາຍ `/tcp` test ທັງໝົດຜ່ານ; ເບຣັ້ນບັນດາ current test account ໃນ Cloudflare online ເວລາ run `connect()` ກັບຄືນ `TCP_ERROR: proxy request failed`, ດັ່ງນັ້ນ `./dist.js` ເປັນຕົ້ນ skip online TCP ກວດສອບ, ສາມາດໃຊ້ `CF_TEST_TCP=1 ./dist.js` ມີກຳນົດຮັບໃຊ້.

### ຂັ້ນຕັນທີ 5: ອຳນວຍຂະໜາດ (`moon-wasm-opt`)

`lib/build.js` ຫຼັງຈາກ compile `release` ຈະກະທັດ `moon-wasm-opt` (Binaryen 125) ທີ່ມາກັບ toolchain ຂອງ MoonBit ເພື່ອເຮັດອຳນວຍຄັ້ງ 2:

| ໄຊ່ | ຂະໜາດ |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (ຫຼຸດ 2.2 KB, ຕໍ່າລົງ 35.9%) |
| ຫຼັງຈາກ compress ດ້ວຍ Brotli | `1.8 KB` |

ລິ້ງຄວາມສະບັບໃຊ້ເປັນ:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

ຕົວປັດໃຈປະກອບເປັນ 3 ກຸ່ມ:

- `--enable-gc --enable-reference-types --enable-multivalue`: ວາດ WasmGC, ແປະເພດ reference ແລະ ວິດີການກັບຄືນຫຼາຍຄ່າ.
- `-O4 --converge`: ອຳນວຍລະດັບສູງສຸດ ແລະ ຊ້ອນຮອບຈົນຂະໜາດບໍ່ປ່ຽນ.
- `--strip-debug --strip-producers --strip-target-features`: ຕັດຂໍ້ມູນ debug ແລະ ເພດເມຕາຂໍ້ມູນທີ່ບໍ່ແມ່ນ runtime.

ມີ 2 ເພດ pass ທີ່ບໍ່ສາມາດໃຊ້ໄດ້: `--gto` / `--remove-unused-types` / `--type-merging` ຕ້ອງການ `--closed-world` ຫມາດຄິດ, ຈະທຳລາຍ library ໂມດູນທີ່ມີ host `imports`; `--minify-imports` ຈະຂຽນຄຸ້ມຊື່ import, ທຳລາຍດັ່ງປະຢຸດ module ແລະ ພຶດທາງ bind ເຂົ້າໃນ `workerd`.

### ຂັ້ນຕັນທີ 6: ຖາງ, ເກມ ແລະ ສົ່ງເຮັດ

#### ຖາງ HTTP

| ວິທີ | ຖາງ | ກ່າວ |
| --- | --- | --- |
| `GET` | `/` | ຂໍ້ມູນ runtime, wasm exports ແລະ JSPI ວິດີ |
| `GET` | `/hello?name=World` | ເຣື່ອງສະແດງ string ເຂົ້າ MoonBit ມີປະເຊີນກັບຄືນ |
| `GET` | `/analyze?text=Hello%20世界%20👋` | ຄວາມຍາວ UTF-16, ຈຳນວນ code point, ຕົວໜຶ່ງ, 3 ຕົວທໍາອິດ, ຜົນກັບກັນ |
| `POST` | `/echo` | string ຂໍຮ້ອງກັບຄືນ (ບໍ່ແມ່ນ POST ກັບຄືນ `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit ຜ່ານ JSPI ກະທັດ `UPSTREAM.fetch` ເທື່ອສູງ |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit ຜ່ານ JSPI ກະທັດ `cloudflare:sockets` |
| ອື່ນ | ຖາງອື່ນ | ກັບຄືນ `404` `{ error: "not_found" }` |

#### ເກມອັດຕະໂນມັດ ແລະ ສົ່ງເຮັດ

`./test.js` ກະທັດ 3 ຂັ້ນກວດສອບຢ່າງຈຳລອງ: ສ້າງ ແລະ ກວດສອບຂະໜາດຫຼຸດ, ກວດສອບ static `wasm:js-string` 5 ຂໍ້ export ແລະ ຕົວຄົງທີ່ `wasm:js/string-constants`, ຮອຍ `workerd` ແລະ ບໍລິການ TCP echo ທ້ອງ ເພື່ອຮັບໃຊ້ test case HTTP/JSPI/TCP ທັງໝົດໃນ `lib/cases.js`.

ສົ່ງເຮັດ online ເຮັດໂດຍ `./dist.js` ແລະ `lib/cloudflare.js` ກະທັດ Cloudflare Workers REST API v4 ເຂົ້າໃຫ້, ບໍ່ຕ້ອງຕິດຕັ້ງ `wrangler`. ກ່ອນສົ່ງເຮັດ ກໍານົດ `CF_ID` ແລະ `CF_TOKEN` ໃນ `~/.config/token/cf.js` (ຫຼືຜ່ານ `CF_CONFIG` ກໍານົດຖາງ):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token ທີ່ມີສິດປັບແປງ Workers";
```

ຫຼັງຈາກກິດ `./dist.js`, ແຄັບຈະຣີໂຄມໄລ້ ແລະ ອັບເກືດ `.wasm`, ອັບໂຫລດ `mooncf-upstream` ແລະ `mooncf-app` ແລ້ວປຽກ `UPSTREAM`, ເປີດ subdomain `workers.dev` ຂອງທັງສອງ, ຈາກນັ້ນກິດ `onlineCases` ກວດສອບ ທີ່ URL online.

#### ແຄັບຄໍາ ທົ່ວໄປ

| ແຄັບຄໍາ | ຄຳອະທິບາຍ |
| --- | --- |
| `bun install` | ຕິດຕັ້ງ dependencies (ລວມ `workerd`) |
| `./build.js` | Build, ອັບເກືດ ແລະ ອອກ `.wasm` ພ້ອມຂະໜາດ Brotli |
| `./test.js` | ກິດ build, static imports ແລະ integration test ໃນ local |
| `./dev.js` | ເປີດ `workerd` ໃນ local (`127.0.0.1:8787`) ພ້ອມ TCP echo service (`127.0.0.1:19999`) |
| `./dist.js` | Deploy ຂຶ້ນ Cloudflare ແລ້ວກິດການກວດສອບ online |
| `CF_TEST_TCP=1 ./dist.js` | Deploy ແລ້ວກິດການກວດສອບ TCP online ແບບຄັດຄຸດ |

## 5. ແຄັບກະຖິບ ຕໍ່ໄປ

ໂຄງການດ້ານນີ້ໄດ້ກວດສອບແລ້ວວ່າ `wasm-gc`, JS String Builtins, JSPI ແລະ `cloudflare:sockets` ວຽກຜ່ານກັນແນວໃດ, ແຄັບກະຖິບຕໍ່ໄປແມ່ນຈະຂະຫຍາຍອິດທິພົນທິດເປັນ library ຕ່ອມໂຕ PostgreSQL ແລະ Redis:

1. **ບໍລິສຸດ transmission ແບບ byte stream (`mooncf/socket`)**: ປັບແປງ request ແບບ text ໜຶ່ງຄັ້ງ ເປັນ long connection binary byte stream (`Bytes` / `Uint8Array`) ສໍາລັບການອ່ານ-ຂຽນ, ສະໜັບສະໜູນ `secureTransport: "off" | "on" | "starttls"`, ການ upgrade `socket.startTls()` ແລະ ການຮັບມື timeout.
2. **Redis client (`mooncf/redis`)**: ສ້າງດ້ວຍ MoonBit ດຽວ, ປະຕິບັດ streaming parsing ແລະ encoding ຂອງ RESP2 / RESP3, ສະໜັບສະໜູນ `AUTH` / `HELLO`, ແຄັບຄໍາ KV/Hash/List/ZSet ທົ່ວໄປ, Pipeline ແລະ `MULTI` / `EXEC`.
3. **PostgreSQL client (`mooncf/pg`)**: ສ້າງດ້ວຍ MoonBit ດຽວ, ປະຕິບັດ Wire Protocol v3, ລວມ `SSLRequest`, `StartupMessage`, ການຢັ້ງຮັບ Cleartext / MD5 / SCRAM-SHA-256, Simple/Extended Query ແບບ parameterized query, ການ transaction ແລະ ການ decode ຕາງສາມະເກີນທົ່ວໄປ.

## 6. ເອກະສານອ້າງອີງ

- [ໂບລອກທາງທິດຕໍ່ໂດຍ MoonBit: ຄຳອະທິບາຍການສະໜັບສະໜູນ JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [ເອກະສານທາງທິດຕໍ່ໂດຍ MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [ໂຮງກະຈາຍ code WebAssembly GC proposal](https://github.com/WebAssembly/gc)
- [ໂຮງກະຈາຍ code WebAssembly JS String Builtins proposal](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) proposal](https://github.com/WebAssembly/js-promise-integration)
- [ໂບລອກທາງທິດຕໍ່ໂດຍ V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [ໂຮງກະຈາຍ code open source Cloudflare workerd](https://github.com/cloudflare/workerd)
- [ເອກະສານ Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [ເອກະສານ Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [URL demo online ຂອງ mooncf](https://mooncf-app.5kk.workers.dev/)
