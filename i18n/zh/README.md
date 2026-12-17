# mooncf

面向 Cloudflare Workers / `workerd` 的 MoonBit `wasm-gc` 工具集与演示工程。仓库按 MoonBit 工作区组织，拆分为可独立发布、按需依赖的模块：

- **`cfcore`**（`3tieto/cfcore`）：公共底层模块——`rt` 最小异步运行时、`socket`（`cloudflare:sockets` 二进制传输与 JSPI 桥）、`codec`（base64/hex）、`crypto`（SHA-256/HMAC/PBKDF2/MD5 与 WebCrypto 桥）。
- **`cfpg`**（`3tieto/cfpg`）：PostgreSQL Wire Protocol v3 客户端，支持 Cleartext/MD5/SCRAM-SHA-256、参数化 Extended Query、事务与 OID 类型解码。
- **`cfvk`**（`3tieto/cfvk`）：Valkey / Redis 客户端，**仅支持 RESP3**，包含增量解码器、KV/集合命令、Pipeline 与 `MULTI`/`EXEC`。
- **`mooncf`**（`3tieto/mooncf`）：演示 Worker（`/pg`、`/valkey`、`/cache`）与基线示例（JS String Builtins 零拷贝、JSPI 异步 `fetch`、`cloudflare:sockets` TCP）。

完整演示 wasm 经 `moon-wasm-opt` 优化后约 137.4 KB（Brotli 48.7 KB）。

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
        SocketJS["src/worker/socket.js — cloudflare:sockets"]

        Index -->|"调用导出函数"| WasmJS
        WasmJS <-->|"零拷贝 String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI 挂起/恢复)"| Upstream
        Wasm -.->|"env.socket_* (JSPI 挂起/恢复)"| SocketJS
    end

    SocketJS -->|"connect() 出站 TCP"| TcpSrv["TCP / PG / Valkey 服务"]
```

`index.js` 负责接收请求与分发路由，`wasm.js` 负责实例化 `.wasm` 并用 JSPI 桥接异步能力，字符串加工和结果拼装运行在 `_build/mooncf.wasm` 中。

### 目录清单

**工作区模块**

- `moon.work`：MoonBit 工作区清单，关联根应用模块与独立库模块
- `cfcore/`（`3tieto/cfcore`）：公共底层模块
  - `cfcore/rt/`：最小异步运行时（`run`、`run_noraise`、`spawn_task`、`Task::wait`、`pause`）
  - `cfcore/socket/`：`Transport` trait、`CfTransport`、`TlsMode`、超时与 latin1 字节桥
  - `cfcore/codec/`：`base64_encode`/`base64_decode`、`hex_encode`/`hex_decode`、`CodecError`
  - `cfcore/crypto/`：WebCrypto 支撑的 `sha256` / `hmac_sha256` / `pbkdf2_sha256` / `random_bytes` / `normalize_password` 与纯 MoonBit `md5_hex`
- `cfpg/`（`3tieto/cfpg`）：PostgreSQL Wire Protocol v3 模块（根包 `@cfpg`）
  - `wire.mbt`、`encode.mbt`、`decode.mbt`、`auth.mbt`、`client.mbt`、`type_generated.mbt`
- `cfvk/`（`3tieto/cfvk`）：Valkey RESP3 模块（根包 `@cfvk`）
  - `resp.mbt`、`encode.mbt`、`decode.mbt`、`client.mbt`、`cmd.mbt`、`collections.mbt`、`pipeline.mbt`、`cmd_generated.mbt`
- `src/`（根模块 `3tieto/mooncf`）：Worker `foreign_library` 包、演示业务与基线示例
  - `src/app.mbt`：Worker 导出函数
  - `src/text/`、`src/fetch/`、`src/tcp/`：基线示例
  - `src/demo/`：`pg_demo.mbt`、`valkey_demo.mbt`、`cache_demo.mbt`

**Worker 宿主胶水（`src/worker/`）**

- `src/worker/index.js`：`workerd` 入口与 HTTP 路由
- `src/worker/wasm.js`：实例化 wasm，并用 JSPI 包装宿主 `env.*` 导入
- `src/worker/socket.js`：`cloudflare:sockets` `connect()` / `startTls()` / 读写 / 超时桥
- `src/worker/crypto.js`：WebCrypto SHA-256 / HMAC / PBKDF2 / 随机数 / SASLprep 桥
- `src/worker/bytes.js`：二进制字符串与 `Uint8Array` 互转
- `src/worker/upstream.js`：上游 fetch 延迟演示

**配置与脚本**

- `moon.mod`、`moon.work`、`cfcore/moon.mod`、`cfpg/moon.mod`、`cfvk/moon.mod`：模块与工作区清单
- `tool/gen_valkey.mjs` -> `cfvk/cmd_generated.mbt`；`tool/gen_pg_types.mjs` -> `cfpg/type_generated.mbt`
- `workerd.capnp`、`build.js` / `lib/build.js`、`test.js` / `lib/*`、`dev.js`、`dist.js`
- `test/`：workerd 与真实 Valkey / PostgreSQL / 缓存集成测试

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
env.socket_* (socket_connect, socket_write, socket_read, socket_start_tls, socket_close, socket_set_timeout, socket_error)
env.crypto_* (crypto_random, crypto_sha256, crypto_hmac_sha256, crypto_pbkdf2_sha256, crypto_normalize)
wasm:js-string: length, charCodeAt, equals, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 字符串常量 global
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
const suspending = (fn) => new WebAssembly.Suspending(fn),
  promising = (fn) => WebAssembly.promising(fn);

const initExports = (env) => {
  const imports = {
      env: {
        fetch: suspending(async (path) => {
          const response = await env.UPSTREAM.fetch(new Request("http://upstream" + path));
          return await response.text();
        }),
        socket_connect: suspending(socketConnect),
        socket_write: suspending(socketWrite),
        socket_read: suspending(socketRead),
        socket_start_tls: suspending(socketStartTls),
        socket_close: socketClose,
        socket_set_timeout: socketSetTimeout,
        socket_error: socketError,
        crypto_random: cryptoRandom,
        crypto_sha256: suspending(cryptoSha256),
        crypto_hmac_sha256: suspending(cryptoHmacSha256),
        crypto_pbkdf2_sha256: suspending(cryptoPbkdf2Sha256),
        crypto_normalize: cryptoNormalize,
      },
    },
    instance = new WebAssembly.Instance(WASM_MODULE, imports),
    wasm_exports = instance.exports;
  return {
    hello: wasm_exports.hello,
    analyze: wasm_exports.analyze,
    fetchSummary: promising(wasm_exports.fetch_summary),
    tcpExchange: promising(wasm_exports.tcp_exchange),
  };
};
```

为了验证挂起与恢复过程，`src/worker/upstream.js` 使用 `await scheduler.wait(ms)` 构造真实的异步延迟：

```js
const STATUS_NOT_FOUND = 404,
  DEFAULT_DELAY_MS = 200,
  DEFAULT_TEXT = "upstream ok";

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname !== "/delay") {
      return Response.json({ error: "not_found" }, { status: STATUS_NOT_FOUND });
    }
    const ms = Number(url.searchParams.get("ms") ?? DEFAULT_DELAY_MS),
      body = url.searchParams.get("text") ?? DEFAULT_TEXT;
    await scheduler.wait(ms);
    return new Response(body, {
      headers: { "content-type": "text/plain; charset=utf-8" },
    });
  },
};
```

请求 `/fetch?path=/delay?ms=300&text=...` 时，V8 通过 `fetchSummary` 进入 Wasm，调用 `host_fetch` 命中 `Suspending` 导入后挂起当前栈帧；待 `upstream.js` 响应返回，V8 恢复栈帧继续执行 `summarize` 并最终兑现 `Promise`。

### 第 4 步：原生 TCP（`cloudflare:sockets`）

出站 TCP 复用同一套 JSPI 机制。`src/tcp/tcp.mbt` 通过共享的 `socket` 模块建连并读写 UTF-8 字节流，最后截取前 64 个字符返回摘要：

```moonbit
///|
pub fn exchange(host : String, port : Int32, request : String) -> String {
  let transport = @socket.connect(host, port) catch {
    @socket.SocketError(msg) => return "TCP_ERROR: " + msg
  }
  defer transport.close()
  ...
}
```

`src/worker/socket.js` 调用 Cloudflare Workers 的 `connect()` 建立长连接（支持 `"off"` / `"on"` / `"starttls"` 与 `socket.startTls()` 升级），读写串行化并记录错误信息：

```js
import { connect } from "cloudflare:sockets";
import { bytesToChars, charsToBytes } from "./bytes.js";

const TLS_OFF = 0,
  TLS_MODE_LI = ["off", "on", "starttls"];

export const socketConnect = async (host, port, mode, timeout_ms) => {
    const handle = { host, port, mode, timeout_ms: Number(timeout_ms) || 0, error: "", closed: false },
      secure_transport = TLS_MODE_LI[mode] ?? TLS_MODE_LI[TLS_OFF];
    try {
      handle.socket = connect({ hostname: host, port }, { secureTransport: secure_transport });
      await withTimeout(handle.socket.opened, handle.timeout_ms, "connect");
    } catch (error) {
      return failError(handle, error);
    }
    return handle;
  },
  socketStartTls = async (handle) => {
    if (handle.closed) return failCode(handle, new Error("socket closed"));
    try {
      resetStreams(handle);
      handle.socket = handle.socket.startTls();
      await withTimeout(handle.socket.opened, handle.timeout_ms, "startTls");
      handle.error = "";
      return OK;
    } catch (error) {
      return failCode(handle, error);
    }
  };
```

所有连接错误都写入 `handle.error`，MoonBit 侧在读写失败或返回 `-1` / `""` 时通过 `socket_error` 取出错误信息并转为 `SocketError`。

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
| `GET` | `/pg`、`/valkey`、`/valkey-*`、`/cache` | PostgreSQL、Valkey 与 Cache-Aside 演示（详见下一节） |
| 其他 | 其他路径 | 返回 `404` `{ error: "not_found" }` |

#### 自动化测试与发布

`./test.js` 会完成构建与体积校验、`wasm:js-string` 静态检查、46 项 MoonBit 单元测试、字节桥测试、两份生成文件的漂移检查、`workerd` 基线路由测试，并在本地 Valkey / PostgreSQL 可达时运行真实集成测试（不可达时明确标记 skipped）。当前共 19 项检查。

线上部署由 `./dist.js` 与 `lib/cloudflare.js` 直接调用 Cloudflare Workers REST API v4 完成，不需要安装 `wrangler`。部署前在 `~/.config/token/cf.js`（或通过 `CF_CONFIG` 指定路径）导出 `CF_ID` 与 `CF_TOKEN`：

### 部署配置（`conf/`、`./init.sh`、`./dist.js`）

- 私有配置放在 `conf/`（已被 `.gitignore` 忽略），存储在私有仓库 `git@atomgit.com:net3/mooncf.conf.git`。
- `./init.sh` 首次克隆 `<origin>.conf.git`（可用 `MOONCF_CONF_URL` 覆盖）到 `conf/`，后续执行 pull 更新。
- `conf/` 与 `conf.example/` 结构一致，分为 `cf/`（线上）与 `dev/`（本地）。配置文件使用扁平环境变量与 `export const` 格式：

```js
// conf/cf/PG.js
export const PG_HOST = 'example.neon.tech'
export const PG_PORT = '5432'
export const PG_DB = 'neondb'
export const PG_USER = 'neondb_owner'
export const PG_PASS = 'replace-with-password'
export const PG_TLS = 'direct' // off | starttls | on/direct
```

- `CF.js` 导出 `CF_NAME = 'mooncf-app'`；`VALKEY.js` 导出 `VALKEY_HOST/PORT/USER/PASS/TLS`。`conf.example/` 提供同名占位文件。
- `./dev.js` 读取 `conf/dev`，注入生成的 `workerd.dev.capnp` 环境变量后启动本地 `workerd`。
- `./dist.js` 为一键部署脚本：构建 wasm、读取 `conf/cf`、上传 `mooncf-app` 与 `mooncf-upstream` 并写入环境变量绑定（`*_PASS` 使用 `secret_text`）、开启 workers.dev，并运行线上测试；配置了 `PG_HOST`/`VALKEY_HOST` 时还会执行 `online-pg`、`online-valkey`、`online-cache`（`CF_TEST_DATA=0` 可跳过数据测试）。

```js
export const CF_ID = "Cloudflare Account ID",
  CF_TOKEN = "具有 Workers 编辑权限的 API Token";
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

## 五、PostgreSQL 与 Valkey 客户端库

### 包结构与依赖方式

工作区按功能拆分并分别发布到 mooncakes（独立模块版本 `0.1.0`）：

```sh
moon add 3tieto/cfpg   # PostgreSQL 客户端
moon add 3tieto/cfvk   # Valkey RESP3 客户端
moon add 3tieto/cfcore # 公共底层（也会被上面两个模块自动依赖）
```

在 `moon.pkg` 中按需导入：

```
import {
  "3tieto/cfpg" @pg,
  "3tieto/cfvk" @valkey,
  "3tieto/cfcore/rt" @rt,
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
}
```

- `cfpg`：https://mooncakes.io/docs/3tieto/cfpg
- `cfvk`：https://mooncakes.io/docs/3tieto/cfvk
- `cfcore`：https://mooncakes.io/docs/3tieto/cfcore
- 演示模块 `mooncf`（0.2.0）：https://mooncakes.io/docs/3tieto/mooncf
- 演示 Worker：https://mooncf-app.5kk.workers.dev

| 模块 / 包 | 职责 |
| --- | --- |
| `3tieto/cfcore`（`rt`、`socket`、`codec`、`crypto`） | 可复用的公共底层：异步运行时、Cloudflare `sockets` 传输、base64/hex、SHA-256/HMAC/PBKDF2/MD5、随机数与 SASLprep |
| `3tieto/cfpg`（`@cfpg`） | PostgreSQL Wire Protocol v3 客户端：Startup/SSLRequest、Cleartext/MD5/SCRAM-SHA-256、Extended Query、事务、OID 类型解码 |
| `3tieto/cfvk`（`@cfvk`） | Valkey / Redis 客户端（仅 RESP3）：增量解码器、`HELLO 3`、KV/Hash/List/Set/ZSet/SCAN、Pipeline、`MULTI`/`EXEC` |
| `3tieto/mooncf`（`src/demo`） | 演示 Worker 业务：`/pg`、`/valkey`、`/cache` 与基线示例 |
| `src/worker/socket.js` / `crypto.js` / `bytes.js` | 通过 JSPI 暴露给 wasm 的薄宿主胶水 |
| `tool/gen_valkey.mjs` / `gen_pg_types.mjs` | 生成 `cfvk/cmd_generated.mbt` 与 `cfpg/type_generated.mbt` |

### 异步模型

库的公开 API 使用 MoonBit `async fn` 编写，例如 `@pg.connect`、`PgClient::query`、`@valkey.connect`、`@valkey.set`、`@valkey.pipeline`。宿主 I/O 与 WebCrypto 在 JS 侧用 `WebAssembly.Suspending` 包装，MoonBit 侧以同步外观调用，由 V8 JSPI 在边界处挂起和恢复 Wasm 栈。Worker 导出入口通过 `@rt.run_noraise(() => { ... })` 驱动异步函数。

### PostgreSQL 示例

```moonbit
#export_name("pg_demo")
pub fn pg_demo(host : String, database : String, user : String, password : String) -> String {
  @rt.run_noraise(() => {
    let client = @pg.connect(
      host,
      port=5432,
      database=database,
      user=Some(user),
      password=Some(password),
      tls=@socket.TlsMode::StartTls,
      connect_timeout_ms=5000,
      timeout_ms=5000,
    ) catch {
      @pg.PgAuthError(msg) => return "PG_AUTH_ERROR: " + msg
      @pg.PgServerError(err) => return "PG_SERVER_ERROR: " + err.message
      @pg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: " + msg
    }
    defer client.close()
    let result = client.query(
      "SELECT $1::text AS name, $2::int AS n, $3::bool AS flag, $4::bytea AS data",
      params=[@pg.text("你好"), @pg.int(42L), @pg.boolean(true), @pg.bytes(b"\x00\xff")],
    )
    let row = result.rows[0]
    let name = match row[0].as_text() { Some(s) => s; None => "" }
    "name=" + name + "|columns=" + result.column_names().join(",")
  })
}
```

支持错误捕获 `PgClientError` 分支：`PgServerError(PgError)` 包含 SQLSTATE、detail、hint、constraint、table、column；`query` 参数使用 Extended Query，避免 SQL 注入；`begin` / `commit` / `rollback` 控制事务。

### Valkey（RESP3）示例

```moonbit
let conn = @valkey.connect(host, port=6379, password=Some("secret"), timeout_ms=3000) catch {
  @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
}
defer conn.close()
let _ = @valkey.set(conn, "user:1", "hello", ex=Some(60L))
let value = @valkey.get(conn, "user:1")
let _ = @valkey.hset(conn, "user:1:profile", [("name", "moon"), ("lang", "zh")])
let profile = @valkey.hgetall(conn, "user:1:profile")
let replies = @valkey.pipeline(conn, [
  @valkey.args_incr("counter"),
  @valkey.args_get("user:1"),
])
let tx = @valkey.transaction(conn, [
  @valkey.args_set("tx:key", "a"),
  @valkey.args_append("tx:key", "b"),
  @valkey.args_get("tx:key"),
])
```

常用命令封装在 `@valkey` 包中：`get`/`get_bytes`、`set`/`set_bytes`、`setnx`、`del`、`exists`、`expire`/`ttl`、`incr`/`incr_by`/`decr`、`mget`/`mset`、`hget`/`hset`/`hgetall`/`hdel`、`lpush`/`rpush`/`lpop`/`rpop`/`lrange`、`sadd`/`srem`/`smembers`/`sismember`、`zadd`/`zrem`/`zrange`/`zrange_with_scores`/`zscore`、`scan`/`scan_all`/`hscan`/`sscan`。Pipeline 友好的命令构造器由 `tool/gen_valkey.mjs` 根据 `tool/valkey_commands.json` 生成到 `cfvk/cmd_generated.mbt`。

### 缓存与数据库联动

`src/demo/cache_demo.mbt` 在同一个 MoonBit 异步流程中先查 Valkey，未命中再连接 PostgreSQL 查询 `SELECT $1::text`，最后写入 Valkey 缓存 300 秒。对应演示路由：

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/pg?host=127.0.0.1&port=5432&database=demo&user=demo&password=...&tls=0` | PostgreSQL 参数化查询、类型往返、事务与错误解析；`tls=0/1/2` 对应 off/starttls/on |
| `GET` | `/valkey?host=127.0.0.1&port=6379&key=...` | Valkey KV 命令演示（别名 `/valkey-kv`） |
| `GET` | `/valkey-ping?...` | `HELLO 3` 握手后 `PING` |
| `GET` | `/valkey-collections?...` | Hash/List/Set/ZSet/SCAN 演示 |
| `GET` | `/valkey-pipeline?...` | Pipeline 与 MULTI/EXEC/DISCARD |
| `GET` | `/db-version` | 返回线上 PostgreSQL `version()` 与 Valkey `INFO server` 版本信息；可分别访问 `/pg-version`、`/valkey-version` |
| `GET` | `/cache?key=...&redis_host=...&redis_port=...&pg_host=...&pg_port=...&database=...&user=...&password=...` | Cache-Aside 演示，首次 `hit=false|source=pg`，二次 `hit=true|source=valkey` |

### 代码生成与测试

```sh
bun tool/gen_valkey.mjs            # 生成 cfvk/cmd_generated.mbt
bun tool/gen_pg_types.mjs          # 生成 cfpg/type_generated.mbt
bun tool/gen_valkey.mjs --check    # 检查生成文件是否同步
```

`./test.js` 现在包含构建、wasm 静态 imports 检查、46 项 MoonBit 单元测试、字节桥测试、生成文件漂移检查、workerd 基线路由测试，以及自动探测本地 Valkey / PostgreSQL 后运行的集成测试（未启动服务时明确标记 skipped）。集成测试可用环境变量配置：`VALKEY_HOST`、`VALKEY_PORT`（默认 `127.0.0.1:22100`）、`PG_HOST`、`PG_PORT`（默认 `127.0.0.1:25432`）、`PG_DATABASE`、`PG_USER`、`PG_PASSWORD`。

本地测试服务示例：

```sh
redis-server --port 22100 --save '' --appendonly no --daemonize yes

docker run -d --name mooncf-pg -p 127.0.0.1:25432:5432 \
  -e POSTGRES_USER=demo -e POSTGRES_PASSWORD=local-secret -e POSTGRES_DB=demo \
  -e POSTGRES_INITDB_ARGS='--auth-host=scram-sha-256' postgres:19
```

当前完整演示 wasm 经 `moon-wasm-opt` 优化后约 137.4 KB（Brotli 48.7 KB），包含 PostgreSQL、SCRAM、MD5、RESP3、Valkey 命令与全部演示路由。

本地回环实测（2026-12-17，workerd 2026-12-16、Redis 8.10.2、PostgreSQL 19.0，取 5 次中位数附近）：

| 场景 | 端到端耗时（含 workerd 调度） |
| --- | --- |
| `/valkey-ping`（TCP 连接 + `HELLO 3` + `PING`） | 约 1.1 ms |
| `/pg`（StartTLS + SCRAM + 参数化查询 + 临时表事务/回滚/错误解析） | 约 2.5 ms |
| `/cache` 命中（Valkey 读取） | 约 1.0 ms |

这些数字仅用于本地回归对比，实际延迟取决于到数据库的网络距离与 TLS 握手。

线上部署由 `./dist.js` 上传 `index.js`、`wasm.js`、`bytes.js`、`socket.js`、`crypto.js` 与 `mooncf.wasm`，并启用 `wasm_esm_integration_builtins` 兼容性标志；`/pg`、`/valkey`、`/cache` 的连接参数通过查询参数传入，无需额外绑定。

## 六、参考资料

- [MoonBit 官方博客：JS String Builtins 支持说明](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit 官方文档](https://docs.moonbitlang.com/en/latest/index.html)
- [mooncakes 包页面](https://mooncakes.io/docs/3tieto/cfpg) / https://mooncakes.io/docs/3tieto/cfvk / https://mooncakes.io/docs/3tieto/cfcore
- [WebAssembly GC 提案仓库](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins 提案](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) 提案](https://github.com/WebAssembly/js-promise-integration)
- [V8 官方博客：Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd 开源仓库](https://github.com/cloudflare/workerd)
- [Cloudflare Workers 文档：TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers 文档：Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf 线上演示地址](https://mooncf-app.5kk.workers.dev/)


## 七、许可证

MIT，见仓库根目录 `LICENSE`。
