# cfcore

`3tieto/cfcore` 是 `cfpg` 与 `cfvk` 共用的 MoonBit `wasm-gc` 底层模块，可单独依赖复用。

## 安装

```sh
moon add 3tieto/cfcore
```

在 `moon.pkg` 中按需导入子包：

```
import {
  "3tieto/cfcore/rt" @rt,
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
}
```

## 子包职责

| 包 | 内容 |
| --- | --- |
| `3tieto/cfcore/rt` | 最小异步运行时：`run`、`run_noraise`、`spawn_task`、`Task::wait`、`pause` |
| `3tieto/cfcore/socket` | `Transport` trait、`SocketError`、`TlsMode`（`Off`/`On`/`StartTls`）、`CfTransport`、latin1 字节桥（`bytes_to_latin1`/`latin1_to_bytes`） |
| `3tieto/cfcore/codec` | `base64_encode`/`base64_decode`、`hex_encode`/`hex_decode`、`CodecError` |
| `3tieto/cfcore/crypto` | `sha256`、`hmac_sha256`、`pbkdf2_sha256`、`random_bytes`、`normalize_password`（宿主 WebCrypto）与纯 MoonBit `md5_hex` |

## 宿主胶水要求

`socket` 与 `crypto` 的宿主函数通过 `env` 导入：

- `socket`：`env.socket_connect` / `socket_write` / `socket_read` / `socket_start_tls` / `socket_close` / `socket_set_timeout` / `socket_error`，参考仓库 `src/worker/socket.js`。
- `crypto`：`env.crypto_random` / `crypto_sha256` / `crypto_hmac_sha256` / `crypto_pbkdf2_sha256` / `crypto_normalize`，参考仓库 `src/worker/crypto.js`。

异步函数（`socket_connect`/`socket_write`/`socket_read`/`socket_start_tls` 与 WebCrypto 哈希/PBKDF2）需用 `WebAssembly.Suspending` 包装，二进制数据使用「每字节一个 UTF-16 code unit」的字符串桥接，参考 `src/worker/wasm.js` 与 `src/worker/bytes.js`。

## 测试

```sh
moon test --target wasm-gc -C cfcore
```

MIT License.
