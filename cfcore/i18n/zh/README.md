# cfcore

`3tieto/cfcore` 是为 Cloudflare Workers（`workerd` + MoonBit `wasm-gc`）设计的底层基础设施包。它把传输抽象、二进制字节桥、编解码与加密原语收拢在一个无外部循环依赖的模块中，供 `3tieto/cfpg`、`3tieto/cfvk` 以及其他协议客户端复用。

## 设计目标与调用关系

在 Workers 环境中，TCP 套接字与 WebCrypto 都是异步 Promise 接口，而 Wasm 模块默认以同步函数签名导出。`cfcore` 站在两者之间，配合 JS 侧的 `WebAssembly.Suspending` 与 `WebAssembly.promising`，把异步等待交给 V8 JSPI 栈切换完成。

```mermaid
flowchart TD
  A["上层协议包（cfpg / cfvk / 用户代码）"] --> B["3tieto/cfcore/socket（Transport / TlsMode）"]
  A --> C["3tieto/cfcore/codec（Base64 / Hex）"]
  A --> D["3tieto/cfcore/crypto（WebCrypto / MD5）"]
  A -. "可选协作调度" .-> E["3tieto/cfcore/rt（Deque 协程调度器）"]
  B --> F["src/worker/socket.js（cloudflare:sockets + JSPI）"]
  D --> G["src/worker/crypto.js（crypto.subtle）"]
```

核心协议逻辑只面向 `Transport` trait 编写，可以在单元测试中替换为内存 Mock，不必每次都启动真实网络环境。

## 安装与导入

在项目目录安装模块：

```sh
moon add 3tieto/cfcore
```

在需要用到的包 `moon.pkg` 中按子包导入：

```
import {
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
  "3tieto/cfcore/rt" @rt,
}
```

## 子包职责

| 子包 | 核心导出与能力 | 底层实现 |
| --- | --- | --- |
| `3tieto/cfcore/socket` | `pub(open) trait Transport`、`CfTransport`、`TlsMode`（`Off` / `On` / `StartTls`、`from_int` / `to_int`）、`bytes_to_latin1` / `latin1_to_bytes` | 宿主 `cloudflare:sockets` + UTF-16 定长码元字符桥 |
| `3tieto/cfcore/codec` | `base64_encode` / `base64_decode`（强制 4 字节对齐填充校验）、`hex_encode` / `hex_decode`、`CodecError` | `moonbitlang/core/encoding/base64` 与 `encoding/hex` |
| `3tieto/cfcore/crypto` | `sha256`、`hmac_sha256`、`pbkdf2_sha256`、`random_bytes`、`normalize_password`、`md5` / `md5_hex` | 宿主 WebCrypto + 纯 MoonBit MD5 |
| `3tieto/cfcore/rt` | `run`、`run_noraise`、`spawn`、`spawn_task`、`Task::wait`、`pause` | 基于 `@deque.Deque` 的单线程 $O(1)$ 协作式调度 |

在纯 JSPI 场景下，上层连接与查询函数无需额外标注 `async`，即可在读写边界直接挂起。只有需要在 MoonBit 内部并发拆分子任务时，再按需引入 `3tieto/cfcore/rt`。

## 快速示例

基于 `@socket.CfTransport` 与 `@codec` 收发原始字节：

```moonbit
let conn = @socket.connect(
  "127.0.0.1",
  8080,
  mode=@socket.TlsMode::from_int(tls_mode),
  timeout_ms=3000,
)
defer conn.close()
let _ = conn.write(b"PING\r\n")
if conn.read() is Some(chunk) {
  let _ = @codec.hex_encode(chunk)
}
```

若需要自行编写内存 Mock 进行协议测试，可直接实现开放的 `@socket.Transport` trait。

## 宿主胶水契约

`socket` 与 `crypto` 子包依赖 JS 宿主通过 `env` 导入表提供对应函数：

- `socket`：`env.socket_connect`、`socket_write`、`socket_read`、`socket_start_tls`、`socket_close`、`socket_set_timeout`、`socket_error`，参考仓库中的 `src/worker/socket.js`。
- `crypto`：`env.crypto_random`、`crypto_sha256`、`crypto_hmac_sha256`、`crypto_pbkdf2_sha256`、`crypto_normalize`，参考仓库中的 `src/worker/crypto.js`。

其中异步宿主函数必须使用 `WebAssembly.Suspending` 包装，二进制载荷通过每字节一个 UTF-16 code unit 的字符串往返，避免额外 UTF-8 编解码损坏原始字节，具体实现见 `src/worker/wasm.js` 与 `src/worker/bytes.js`。

## 开发与测试

在工作区根目录执行检查与测试：

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfcore/codec -p 3tieto/cfcore/crypto -p 3tieto/cfcore/socket -p 3tieto/cfcore/rt
```

注意不要在独立运行的单元测试路径中拉入 `env.socket_*` 或 `env.crypto_*` 宿主符号，以免 `moon test` 运行器因缺少宿主模块而无法实例化。

## 许可证

MIT，见仓库根目录 `LICENSE`。
