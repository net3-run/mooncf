# mooncf

MoonBit `wasm-gc` 与独立 `workerd` 的最小实践工程。当前已跑通 HTTP 路由、JS String Builtins 零拷贝字符串、JSPI 异步 `fetch` 与 `cloudflare:sockets` TCP 连接，优化后 `.wasm` 体积为 4.0 KB（Brotli 压缩后 1.8 KB）。

在此基线之上，项目下一步将基于 Cloudflare `connect()` 封装给 MoonBit `wasm-gc` 使用的 PostgreSQL（Wire Protocol v3）与 Redis（RESP2 / RESP3）原生连接库。

## 一、背景

Cloudflare Workers 及其开源运行时 `workerd` 运行在 V8 Isolates 上，对脚本包体大小和冷启动耗时有严格限制。在这样的环境下引入非 JavaScript 语言，过去主要卡在三件事上：

- **运行时体积**：带垃圾回收的语言（例如 Go）通常要把运行时和 GC 一起打进 `.wasm`，体积往往达到数 MB；Rust 体积虽小，但业务逻辑中需要处理所有权与 `wasm-bindgen` 胶水。
- **字符串编解码开销**：传统 Wasm 没有原生字符串类型，每次 JS 与 Wasm 互相传字符串都要在线性内存中做 UTF-8 / UTF-16 转换与内存拷贝。
- **异步 I/O 适配**：边缘逻辑大量依赖 `fetch` 与网络连接，传统同步 Wasm 无法直接等待 JS `Promise`，改用 Asyncify 插桩又会放大产物体积。

MoonBit 与三项 WebAssembly 特性同时解决了这三类问题：

- **WasmGC**：对象布局与垃圾回收直接交给宿主 V8 引擎负责，不需要在 `.wasm` 中打包运行时。
- **JS String Builtins**：通过 `wasm:js-string` 和 `wasm:js/string-constants`，让 MoonBit `String` 直接对应 V8 中的 JS 字符串对象，实现零拷贝传参和返回。
- **JSPI（JavaScript Promise Integration）**：通过 `WebAssembly.Suspending` 和 `WebAssembly.promising`，由 V8 挂起和恢复 Wasm 调用栈，使 MoonBit 可以用普通同步写法调用宿主的异步 API。

早期 `workerd` 在加载静态 `.wasm` 模块时没有传入 JS String Builtins 所需的编译选项，导致带有 `wasm:js-string` 的模块实例化失败。新版 `workerd`（本文验证版本 `workerd@1.20261216.1` / V8 `16.0.141.12`）新增了 `wasm_esm_integration_builtins` 兼容性标志，同时原生提供 JSPI，使这套组合可以在本地和线上完整运行。

## 二、目标

1. 提供一个可直接拆解和复用的 MoonBit `wasm-gc` + `workerd` 最小工程模板。
2. 验证 `JS String Builtins` 在 ASCII、中文与 Emoji 代理对上的零拷贝互通。
3. 验证通过 JSPI 桥接异步 `fetch` 与 `cloudflare:sockets` 出站 TCP 连接。
4. 给出 `moon-wasm-opt` 体积裁剪参数、本地自动化测试与 Cloudflare API 发布脚本，为后续封装 PostgreSQL / Redis 连接库打好基础。

## 三、结构与工具链

### 调用关系

```mermaid
flowchart TD
    Client["HTTP Client (curl / 浏览器)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP 路由"]
        WasmJS["src/worker/wasm.js — JSPI 包装 (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"调用导出函数"| WasmJS
        WasmJS <-->|"零拷贝 String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI 挂起/恢复)"| Upstream
        Wasm -.->|"env.tcp (JSPI 挂起/恢复)"| TcpJS
    end

    TcpJS -->|"connect() 出站 TCP"| TcpSrv["TCP 服务 (127.0.0.1:19999 / 公网)"]
```

`index.js` 负责接收请求与分发路由，`wasm.js` 负责实例化 `.wasm` 并用 JSPI 桥接异步能力，字符串加工和结果拼装运行在 `_build/mooncf.wasm` 中。

### 目录清单

**MoonBit 源码（`src/`）**

- `src/moon.pkg`：根包配置，声明 `foreign_library` 类型与 `wasm-gc` 链接选项
- `src/app.mbt`：导出 `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`：`text.mbt` 与 `moon.pkg`，字符串拼接与 Unicode 分析
- `src/fetch/`：`fetch.mbt` 与 `moon.pkg`，导入 `env.fetch` 并返回响应摘要
- `src/tcp/`：`tcp.mbt` 与 `moon.pkg`，导入 `env.tcp` 并返回 TCP 响应摘要

**Worker 宿主层（`src/worker/`）**

- `src/worker/index.js`：`workerd` 入口与 HTTP 路由
- `src/worker/wasm.js`：实例化 wasm，并用 JSPI 包装 `fetch` / `tcp`
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` 读写实现
- `src/worker/upstream.js`：带 `scheduler.wait()` 延迟的上游 Worker

**配置与脚本（根目录与 `lib/`）**

- `workerd.capnp`：本地独立 `workerd` 配置
- `moon.mod`、`package.json`：MoonBit 模块与 Bun 依赖清单
- `build.js` / `lib/build.js`：编译 MoonBit、`moon-wasm-opt` 压缩与 Brotli 体积统计
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：静态 imports 检查与 `workerd` 集成测试
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：启动本地 `workerd` 与 TCP echo 服务
- `dist.js` / `lib/cloudflare.js`：通过 Cloudflare API 上传 Worker 并做线上验证

### 工具链版本

| 工具 | 版本 |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## 四、一步一步动手

### 第 1 步：先跑起来

安装依赖后运行 `./test.js`，确认本机 MoonBit、Bun 与 `workerd` 均可正常协作：

```sh
bun install
./test.js
```

测试通过后输出如下：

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

如需手动请求各个路由，可运行 `./dev.js` 启动本地服务。该脚本会同时监听 `127.0.0.1:8787`（HTTP）和 `127.0.0.1:19999`（TCP echo）：

```sh
./dev.js
```

随后可以用 `curl` 验证接口：

```sh
# 运行时、导出函数与 JSPI 支持状态
curl http://127.0.0.1:8787/

# 传入中文参数，返回问候字符串
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# 混合 ASCII、中文与 Emoji 的字符串分析
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST 多行文本往返
curl -X POST --data-binary 'line1
你好 👋' http://127.0.0.1:8787/echo

# 经 JSPI 异步请求上游延迟接口
curl 'http://127.0.0.1:8787/fetch'

# 经 JSPI 与 connect() 请求本地 19999 端口 TCP echo 服务
curl 'http://127.0.0.1:8787/tcp'

# 经 TCP 向 example.com:80 发送原始 HTTP/1.0 请求
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

仓库代码也已部署到 <https://mooncf-app.5kk.workers.dev/>，把上述命令中的 `http://127.0.0.1:8787` 替换为线上地址即可直接访问（线上 TCP 的限制见第 4 步）。

### 第 2 步：字符串零拷贝（JS String Builtins）

没有 JS String Builtins 时，JS 与 Wasm 交换字符串需要经线性内存做编码转换与复制。开启该特性后，MoonBit 的 `String` 直接对应 V8 的原生 JS 字符串引用，函数传参、返回和字符串拼接都不再拷贝线性内存。

根包配置文件 `src/moon.pkg` 如下：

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

`foreign_library` 表示根包编译为供宿主调用的库模块。子包 `src/text/moon.pkg`、`src/fetch/moon.pkg` 与 `src/tcp/moon.pkg` 声明为 `pkgtype(kind: "library")`，并配置了相同的 `wasm-gc` 链接选项。

`src/app.mbt` 使用 `#export_name(...)` 导出入口函数，`src/text/text.mbt` 直接使用标准字符串方法：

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

传入 `"Hello 世界 👋"` 时，`/analyze` 返回 `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`。Emoji `👋` 占 2 个 UTF-16 代码单元，因此 `length()` 为 `11`，按 Unicode 码点计数的 `char_length()` 为 `10`，`rev()` 也不会拆坏代理对。

宿主侧必须在 `workerd.capnp` 中打开兼容性标志：

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

若缺少该标志，`workerd` 会把 `wasm:js-string` 当成普通 import 查找，导致实例化失败。

用 `lib/wasm.js` 解析 `_build/mooncf.wasm` 可以看到全部静态 imports：

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 个字符串常量 global
```

而在 `workerd` 运行时访问 `GET /`，`WebAssembly.Module.imports()` 只会返回 `env`，因为 builtins 和字符串常量已由 embedder 直接提供。

### 第 3 步：异步 `fetch`（JSPI）

`moonbitlang/core/async` 目前没有 `wasm-gc` 事件循环实现，直接调用 `@async.sleep` 会报 `sleep() is unimplemented on WASM backend`。本项目采用 JSPI 接入异步 I/O：MoonBit 侧保持同步函数写法，等待期间由 V8 挂起和恢复 Wasm 调用栈。

先在 `src/fetch/fetch.mbt` 中按同步签名声明宿主导入函数 `env.fetch`：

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

接着在 `src/worker/wasm.js` 两侧做好 JSPI 包装：异步导入用 `WebAssembly.Suspending` 包装，异步入口用 `WebAssembly.promising` 导出为返回 `Promise` 的函数：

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

为了验证挂起与恢复过程，`src/worker/upstream.js` 使用 `await scheduler.wait(ms)` 构造真实的异步延迟：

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

请求 `/fetch?path=/delay?ms=300&text=...` 时，V8 通过 `fetchSummary` 进入 Wasm，调用 `host_fetch` 命中 `Suspending` 导入后挂起当前栈帧；待 `upstream.js` 响应返回，V8 恢复栈帧继续执行 `summarize` 并最终兑现 `Promise`。

### 第 4 步：原生 TCP（`cloudflare:sockets`）

出站 TCP 复用同一套 JSPI 机制。`src/tcp/tcp.mbt` 声明 `host_tcp` 导入，并截取前 64 个字符返回摘要：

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

`src/worker/tcp.js` 调用 Cloudflare Workers 的 `connect()` 建立连接并读写流数据，单次读取上限为 `MAX_BYTES = 65536`，结束时在 `finally` 中关闭 socket：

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

`src/worker/wasm.js` 对 `tcpExchange` 加了 `try/catch`，遇到连接异常会向 MoonBit 返回 `"TCP_ERROR: <错误信息>"`。

本地运行需要允许 `workerd` 访问本地回环与网络。`workerd.capnp` 配置了 `internet` 服务：

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

配套的 `lib/tcp-server.js` 监听 `127.0.0.1:19999`，收到数据后回写 `"echo:" + payload` 并关闭连接。本地独立 `workerd` 下 `/tcp` 测试全部通过；当前测试账号在 Cloudflare 线上执行 `connect()` 返回 `TCP_ERROR: proxy request failed`，因此 `./dist.js` 默认跳过线上 TCP 校验，可通过 `CF_TEST_TCP=1 ./dist.js` 强制运行。

### 第 5 步：体积优化（`moon-wasm-opt`）

`lib/build.js` 在 `release` 编译之后调用 MoonBit 工具链自带的 `moon-wasm-opt`（Binaryen 125）做二次优化：

| 阶段 | 大小 |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB`（减少 2.2 KB，降幅 35.9%） |
| Brotli 压缩后 | `1.8 KB` |

使用的命令如下：

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

参数作用分成三组：

- `--enable-gc --enable-reference-types --enable-multivalue`：开启 WasmGC、引用类型与多返回值支持。
- `-O4 --converge`：最高级别优化并迭代至体积不再变化。
- `--strip-debug --strip-producers --strip-target-features`：移除调试信息与非运行时元数据段。

有两类 pass 不能启用：`--gto` / `--remove-unused-types` / `--type-merging` 需要 `--closed-world` 假设，会破坏带宿主 `imports` 的库模块；`--minify-imports` 会改写导入名称，破坏 `workerd` 的模块与内建绑定约定。

### 第 6 步：路由、测试与发布

#### HTTP 路由

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/` | 运行时、wasm exports 与 JSPI 支持信息 |
| `GET` | `/hello?name=World` | 字符串传入 MoonBit 拼接问候后返回 |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 长度、码点数、首字符、前 3 字符、反转结果 |
| `POST` | `/echo` | 请求体字符串往返（非 POST 返回 `405`） |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit 经 JSPI 调用上游 `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit 经 JSPI 调用 `cloudflare:sockets` |
| 其他 | 其他路径 | 返回 `404` `{ error: "not_found" }` |

#### 自动化测试与发布

`./test.js` 依次完成三步验证：构建并校验体积缩小、静态检查 `wasm:js-string` 5 项导出与 `wasm:js/string-constants` 常量、拉起 `workerd` 与本地 TCP echo 服务运行 `lib/cases.js` 中的全部 HTTP/JSPI/TCP 用例。

线上部署由 `./dist.js` 与 `lib/cloudflare.js` 直接调用 Cloudflare Workers REST API v4 完成，不需要安装 `wrangler`。部署前在 `~/.config/token/cf.js`（或通过 `CF_CONFIG` 指定路径）导出 `CF_ID` 与 `CF_TOKEN`：

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "具有 Workers 编辑权限的 API Token";
```

执行 `./dist.js` 后，脚本会重新编译优化 `.wasm`，上传 `mooncf-upstream` 与 `mooncf-app` 并绑定 `UPSTREAM`、开启两者的 `workers.dev` 子域名，然后对线上地址执行 `onlineCases` 校验。

#### 常用命令

| 命令 | 说明 |
| --- | --- |
| `bun install` | 安装依赖（含 `workerd`） |
| `./build.js` | 构建、优化并输出 `.wasm` 与 Brotli 大小 |
| `./test.js` | 运行构建、静态 imports 与本地集成测试 |
| `./dev.js` | 启动本地 `workerd`（`127.0.0.1:8787`）与 TCP echo 服务（`127.0.0.1:19999`） |
| `./dist.js` | 发布到 Cloudflare 并跑线上验证 |
| `CF_TEST_TCP=1 ./dist.js` | 发布并强制运行线上 TCP 校验 |

## 五、下一步计划

当前工程已经验证了 `wasm-gc`、JS String Builtins、JSPI 与 `cloudflare:sockets` 的协作方式，后续计划基于此把能力扩展为独立的 PostgreSQL 与 Redis 客户端库：

1. **字节流传输层（`mooncf/socket`）**：把当前单次文本请求改造为长连接二进制字节流（`Bytes` / `Uint8Array`）读写桥接，支持 `secureTransport: "off" | "on" | "starttls"`、`socket.startTls()` 升级以及超时处理。
2. **Redis 客户端（`mooncf/redis`）**：用纯 MoonBit 实现 RESP2 / RESP3 流式解析与编码，支持 `AUTH` / `HELLO`、常用 KV/Hash/List/ZSet 命令、Pipeline 与 `MULTI` / `EXEC`。
3. **PostgreSQL 客户端（`mooncf/pg`）**：用纯 MoonBit 实现 Wire Protocol v3，包括 `SSLRequest`、`StartupMessage`、Cleartext / MD5 / SCRAM-SHA-256 认证、Simple/Extended Query 参数化查询、事务与常用类型解码。

## 六、参考资料

- [MoonBit 官方博客：JS String Builtins 支持说明](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit 官方文档](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC 提案仓库](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins 提案](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) 提案](https://github.com/WebAssembly/js-promise-integration)
- [V8 官方博客：Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd 开源仓库](https://github.com/cloudflare/workerd)
- [Cloudflare Workers 文档：TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers 文档：Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf 线上演示地址](https://mooncf-app.5kk.workers.dev/)
