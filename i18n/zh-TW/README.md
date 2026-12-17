# mooncf

MoonBit `wasm-gc` 與獨立 `workerd` 的最小實踐工程。當前已跑通 HTTP 路由、JS String Builtins 零拷貝字串、JSPI 異步 `fetch` 與 `cloudflare:sockets` TCP 連線，優化後 `.wasm` 體積為 4.0 KB（Brotli 壓縮後 1.8 KB）。

在此基線之上，專案下一步將基於 Cloudflare `connect()` 封裝給 MoonBit `wasm-gc` 使用的 PostgreSQL（Wire Protocol v3）與 Redis（RESP2 / RESP3）原生連線函式庫。

## 一、背景

Cloudflare Workers 及其開源執行時 `workerd` 運行在 V8 Isolates 上，對腳本包體大小和冷啟動耗時有嚴格限制。在這樣的環境下引入非 JavaScript 語言，過去主要卡在三件事上：

- **執行時體積**：帶垃圾回收的語言（例如 Go）通常要將執行時和 GC 一起打進 `.wasm`，體積往往達到數 MB；Rust 體積雖小，但業務邏輯中需要處理所有權與 `wasm-bindgen` 膠水。
- **字串編解碼開銷**：傳統 Wasm 沒有原生字串型別，每次 JS 與 Wasm 互相傳字串都要在線性記憶體中做 UTF-8 / UTF-16 轉換與記憶體拷貝。
- **異步 I/O 適配**：邊緣邏輯大量依賴 `fetch` 與網路連線，傳統同步 Wasm 無法直接等待 JS `Promise`，改用 Asyncify 插樁又會放大產物體積。

MoonBit 與三項 WebAssembly 特性同時解決了這三類問題：

- **WasmGC**：物件佈局與垃圾回收直接交給宿主 V8 引擎負責，不需要在 `.wasm` 中打包執行時。
- **JS String Builtins**：透過 `wasm:js-string` 和 `wasm:js/string-constants`，讓 MoonBit `String` 直接對應 V8 中的 JS 字串物件，實現零拷貝傳參和返回。
- **JSPI（JavaScript Promise Integration）**：透過 `WebAssembly.Suspending` 和 `WebAssembly.promising`，由 V8 掛起和恢復 Wasm 呼叫堆疊，使 MoonBit 可以用普通同步寫法呼叫宿主的異步 API。

早期 `workerd` 在載入靜態 `.wasm` 模組時沒有傳入 JS String Builtins 所需的編譯選項，導致帶有 `wasm:js-string` 的模組例示化失敗。新版 `workerd`（本文驗證版本 `workerd@1.20261216.1` / V8 `16.0.141.12`）新增了 `wasm_esm_integration_builtins` 相容性標誌，同時原生提供 JSPI，使這套組合可以在本地和線上完整運行。

## 二、目標

1. 提供一個可直接拆解和重用的 MoonBit `wasm-gc` + `workerd` 最小工程模板。
2. 驗證 `JS String Builtins` 在 ASCII、中文與 Emoji 代理對上的零拷貝互通。
3. 驗證透過 JSPI 橋接異步 `fetch` 與 `cloudflare:sockets` 出站 TCP 連線。
4. 給出 `moon-wasm-opt` 體積裁減參數、本機自動化測試與 Cloudflare API 發佈腳本，為後續封裝 PostgreSQL / Redis 連線函式庫打好基礎。

## 三、結構與工具鏈

### 呼叫關係

```mermaid
flowchart TD
    Client["HTTP Client (curl / 瀏覽器)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP 路由"]
        WasmJS["src/worker/wasm.js — JSPI 封裝 (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"呼叫導出函數"| WasmJS
        WasmJS <-->|"零拷貝 String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI 掛起/恢復)"| Upstream
        Wasm -.->|"env.tcp (JSPI 掛起/恢復)"| TcpJS
    end

    TcpJS -->|"connect() 出站 TCP"| TcpSrv["TCP 服務 (127.0.0.1:19999 / 公網)"]
```

`index.js` 負責接收請求與分發路由，`wasm.js` 負責例示化 `.wasm` 並用 JSPI 橋接異步能力，字串加工和結果組裝運行在 `_build/mooncf.wasm` 中。

### 目錄清單

**MoonBit 原始碼（`src/`）**

- `src/moon.pkg`：根套件設定，宣告 `foreign_library` 型別與 `wasm-gc` 連結選項
- `src/app.mbt`：匯出 `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`：`text.mbt` 與 `moon.pkg`，字串拼接與 Unicode 分析
- `src/fetch/`：`fetch.mbt` 與 `moon.pkg`，匯入 `env.fetch` 並回應摘要
- `src/tcp/`：`tcp.mbt` 與 `moon.pkg`，匯入 `env.tcp` 並傳回 TCP 回應摘要

**Worker 主機層（`src/worker/`）**

- `src/worker/index.js`：`workerd` 入口與 HTTP 路由
- `src/worker/wasm.js`：實例化 wasm，並用 JSPI 包裝 `fetch` / `tcp`
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` 讀寫實現
- `src/worker/upstream.js`：帶 `scheduler.wait()` 延遲的上游 Worker

**設定與指令碼（根目錄與 `lib/`）**

- `workerd.capnp`：本機獨立 `workerd` 設定
- `moon.mod`、`package.json`：MoonBit 模組與 Bun 依賴清單
- `build.js` / `lib/build.js`：編譯 MoonBit、`moon-wasm-opt` 壓縮與 Brotli 容量統計
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：靜態 imports 檢查與 `workerd` 整合測試
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：啟動本機 `workerd` 與 TCP echo 服務
- `dist.js` / `lib/cloudflare.js`：透過 Cloudflare API 上傳 Worker 並進行線上驗證

### 工具鏈版本

| 工具 | 版本 |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## 四、一步一步動手

### 第 1 步：先跑起來

安裝依賴後執行 `./test.js`，確認本機 MoonBit、Bun 與 `workerd` 均可正常協作：

```sh
bun install
./test.js
```

測試通過後輸出如下：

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

如需手動請求各個路由，可執行 `./dev.js` 啟動本機服務。該指令碼會同時監聽 `127.0.0.1:8787`（HTTP）與 `127.0.0.1:19999`（TCP echo）：

```sh
./dev.js
```

隨後可以用 `curl` 驗證介面：

```sh
# 執行時、匯出函式與 JSPI 支援狀態
curl http://127.0.0.1:8787/

# 傳入中文參數，傳回問候字串
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# 混合 ASCII、中文與 Emoji 的字串分析
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST 多行文字往返
curl -X POST --data-binary 'line1
你好 👋' http://127.0.0.1:8787/echo

# 經 JSPI 異步請求上游延遲介面
curl 'http://127.0.0.1:8787/fetch'

# 經 JSPI 與 connect() 請求本機 19999 埠 TCP echo 服務
curl 'http://127.0.0.1:8787/tcp'

# 經 TCP 向 example.com:80 傳送原始 HTTP/1.0 請求
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

倉庫程式碼也已部署到 <https://mooncf-app.5kk.workers.dev/>，將上述命令中的 `http://127.0.0.1:8787` 替換為線上位址即可直接存取（線上 TCP 的限制見第 4 步）。

### 第 2 步：字串零拷貝（JS String Builtins）

沒有 JS String Builtins 時，JS 與 Wasm 交換字串需要透過線性記憶體進行編碼轉換與複製。開啟此功能後，MoonBit 的 `String` 直接對應 V8 的原生 JS 字串引用，函式傳參、傳回與字串拼接都不再拷貝線性記憶體。

根套件設定檔 `src/moon.pkg` 如下：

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

`foreign_library` 表示根套件編譯成供主機呼叫的庫模組。子套件 `src/text/moon.pkg`、`src/fetch/moon.pkg` 與 `src/tcp/moon.pkg` 宣告為 `pkgtype(kind: "library")`，並配置了相同的 `wasm-gc` 連結選項。

`src/app.mbt` 使用 `#export_name(...)` 匯出入口函式，`src/text/text.mbt` 直接使用標準字串方法：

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

傳入 `"Hello 世界 👋"` 時，`/analyze` 傳回 `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`。Emoji `👋` 佔 2 個 UTF-16 代碼單元，因此 `length()` 為 `11`，以 Unicode 碼點計數的 `char_length()` 為 `10`，`rev()` 也不會拆壞代理對。

主機側必須在 `workerd.capnp` 中開啟相容性標誌：

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

若缺少此標誌，`workerd` 會把 `wasm:js-string` 當成一般 import 搜尋，導致實例化失敗。

用 `lib/wasm.js` 解析 `_build/mooncf.wasm` 可以看到全部靜態 imports：

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 個字串常量 global
```

而在 `workerd` 執行時存取 `GET /`，`WebAssembly.Module.imports()` 只會傳回 `env`，因為 builtins 與字串常量已由 embedder 直接提供。

### 第 3 步：異步 `fetch`（JSPI）

`moonbitlang/core/async` 目前沒有 `wasm-gc` 事件迴圈實現，直接呼叫 `@async.sleep` 會回報 `sleep() is unimplemented on WASM backend`。本專案採用 JSPI 接入異步 I/O：MoonBit 側維持同步函式寫法，等待期間由 V8 掛起與恢復 Wasm 呼叫堆疊。

先在 `src/fetch/fetch.mbt` 中按同步簽名聲明宿主導入函數 `env.fetch`：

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

接著在 `src/worker/wasm.js` 兩側做好 JSPI 包裝：異步導入用 `WebAssembly.Suspending` 包裝，異步入口用 `WebAssembly.promising` 匯出為返回 `Promise` 的函數：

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

為了驗證掛起與恢復過程，`src/worker/upstream.js` 使用 `await scheduler.wait(ms)` 構造真實的異步延遲：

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

請求 `/fetch?path=/delay?ms=300&text=...` 時，V8 透過 `fetchSummary` 進入 Wasm，呼叫 `host_fetch` 命中 `Suspending` 導入後掛起目前棧幀；待 `upstream.js` 回應返回，V8 恢復棧幀繼續執行 `summarize` 並最終兌現 `Promise`。

### 第 4 步：原生 TCP（`cloudflare:sockets`）

出站 TCP 複用同一套 JSPI 機制。`src/tcp/tcp.mbt` 宣告 `host_tcp` 匯入，並擷取前 64 個字元傳回摘要：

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

`src/worker/tcp.js` 呼叫 Cloudflare Workers 的 `connect()` 建立連線並讀寫流資料，單次讀取上限為 `MAX_BYTES = 65536`，結束時在 `finally` 中關閉 socket：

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

`src/worker/wasm.js` 對 `tcpExchange` 加了 `try/catch`，遇到連線異常會向 MoonBit 傳回 `"TCP_ERROR: <錯誤訊息>"`。

本機執行需要允許 `workerd` 存取本機回圈與網路。`workerd.capnp` 配置了 `internet` 服務：

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

配套的 `lib/tcp-server.js` 監聽 `127.0.0.1:19999`，收到資料後回寫 `"echo:" + payload` 並關閉連線。本機獨立 `workerd` 下 `/tcp` 測試全部通過；目前測試帳號在 Cloudflare 線上執行 `connect()` 傳回 `TCP_ERROR: proxy request failed`，因此 `./dist.js` 預設跳過線上 TCP 校驗，可透過 `CF_TEST_TCP=1 ./dist.js` 強制執行。

### 第 5 步：體積優化（`moon-wasm-opt`）

`lib/build.js` 在 `release` 編譯之後，呼叫 MoonBit 工具鏈自帶的 `moon-wasm-opt`（Binaryen 125）做二次優化：

| 階段 | 大小 |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB`（減少 2.2 KB，降幅 35.9%） |
| Brotli 壓縮後 | `1.8 KB` |

使用的命令如下：

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

參數作用分成三組：

- `--enable-gc --enable-reference-types --enable-multivalue`：開啟 WasmGC、引用類型與多傳回值支援。
- `-O4 --converge`：最高級別優化並迭代至體積不再變化。
- `--strip-debug --strip-producers --strip-target-features`：移除除錯資訊與非執行時中繼資料段。

有兩類 pass 不能啟用：`--gto` / `--remove-unused-types` / `--type-merging` 需要 `--closed-world` 假設，會破壞帶宿主 `imports` 的函式庫模組；`--minify-imports` 會改寫匯入名稱，破壞 `workerd` 的模組與內建綁定約定。

### 第 6 步：路由、測試與發布

#### HTTP 路由

| 方法 | 路徑 | 說明 |
| --- | --- | --- |
| `GET` | `/` | 執行時、wasm exports 與 JSPI 支援資訊 |
| `GET` | `/hello?name=World` | 字串傳入 MoonBit 拼接問候後傳回 |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 長度、碼點數、首字元、前 3 個字元、反轉結果 |
| `POST` | `/echo` | 請求體字串往返（非 POST 傳回 `405`） |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit 經 JSPI 呼叫上游 `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit 經 JSPI 呼叫 `cloudflare:sockets` |
| 其他 | 其他路徑 | 傳回 `404` `{ error: "not_found" }` |

#### 自動化測試與發布

`./test.js` 依次完成三步驗證：建置並校驗體積縮小、靜態檢查 `wasm:js-string` 5 項匯出與 `wasm:js/string-constants` 常數、拉起 `workerd` 與本機 TCP echo 服務執行 `lib/cases.js` 中的全部 HTTP/JSPI/TCP 用例。

線上部署由 `./dist.js` 與 `lib/cloudflare.js` 直接呼叫 Cloudflare Workers REST API v4 完成，不需要安裝 `wrangler`。部署前在 `~/.config/token/cf.js`（或透過 `CF_CONFIG` 指定路徑）匯出 `CF_ID` 與 `CF_TOKEN`：

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "具有 Workers 編輯權限的 API Token";
```

執行 `./dist.js` 後，腳本會重新編譯優化 `.wasm`，上傳 `mooncf-upstream` 與 `mooncf-app` 並綁定 `UPSTREAM`、開啟兩者的 `workers.dev` 子網域，然後對線上地址執行 `onlineCases` 校驗。

#### 常用命令

| 命令 | 說明 |
| --- | --- |
| `bun install` | 安裝依賴（含 `workerd`） |
| `./build.js` | 建置、優化並輸出 `.wasm` 與 Brotli 大小 |
| `./test.js` | 執行建置、靜態 imports 與本地整合測試 |
| `./dev.js` | 啟動本地 `workerd`（`127.0.0.1:8787`）與 TCP echo 服務（`127.0.0.1:19999`） |
| `./dist.js` | 發布到 Cloudflare 並跑線上驗證 |
| `CF_TEST_TCP=1 ./dist.js` | 發布並強制執行線上 TCP 校驗 |

## 五、下一步計劃

目前工程已驗證了 `wasm-gc`、JS String Builtins、JSPI 與 `cloudflare:sockets` 的協作方式，後續計劃基於此將能力擴展為獨立的 PostgreSQL 與 Redis 客戶端庫：

1. **位元流傳輸層（`mooncf/socket`）**：將目前單次文字請求改為長連接二進位位元流（`Bytes` / `Uint8Array`）讀寫橋接，支援 `secureTransport: "off" | "on" | "starttls"`、`socket.startTls()` 升級以及逾時處理。
2. **Redis 客戶端（`mooncf/redis`）**：以純 MoonBit 實作 RESP2 / RESP3 串流解析與編碼，支援 `AUTH` / `HELLO`、常用 KV/Hash/List/ZSet 命令、Pipeline 與 `MULTI` / `EXEC`。
3. **PostgreSQL 客戶端（`mooncf/pg`）**：以純 MoonBit 實作 Wire Protocol v3，包括 `SSLRequest`、`StartupMessage`、Cleartext / MD5 / SCRAM-SHA-256 認證、Simple/Extended Query 參數化查詢、事務與常用類型解碼。

## 六、參考資料

- [MoonBit 官方部落格：JS String Builtins 支援說明](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit 官方文件](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC 提案倉庫](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins 提案](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) 提案](https://github.com/WebAssembly/js-promise-integration)
- [V8 官方部落格：介紹 WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd 開放原始碼倉庫](https://github.com/cloudflare/workerd)
- [Cloudflare Workers 文件：TCP 套接字 (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers 文件：相容性標誌](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf 線上演示位址](https://mooncf-app.5kk.workers.dev/)
