# cfpg

`3tieto/cfpg` 是面向 Cloudflare Workers（`workerd` + MoonBit `wasm-gc`）的 PostgreSQL Wire Protocol v3 客户端库。它直接在 `3tieto/cfcore/socket` 与 `3tieto/cfcore/crypto` 之上实现二进制报文编解码、认证握手、Extended Query 参数化查询和事务控制。

## 工作原理

因为宿主 `socket` 与 WebCrypto 已通过 V8 JSPI 封装，所以 `cfpg` 的 `connect`、`query`、`exec` 等接口全部保持同步签名，既不引入额外 `async` 闭包分配，也不强制依赖上层协程运行时。

```mermaid
flowchart TD
  A["用户代码（@cfpg.connect）"] --> B["StartTls? 发送 SSLRequest 并升级 TLS"]
  B --> C["StartupMessage + SCRAM-SHA-256 / MD5 / Cleartext"]
  C --> D["errdefer client.close()（失败自动释放连接）"]
  D --> E["query / exec（Extended Query P/B/D/E/S）"]
  E --> F["FrameDecoder（bitstring 模式零拷贝拆帧）"]
```

如果连接初始化阶段出现网络错误、TLS 拒绝或认证失败，`connect_with` 会通过 `errdefer` 自动关闭底层传输句柄，避免泄漏套接字。

## 安装与导入

安装 `3tieto/cfpg`：

```sh
moon add 3tieto/cfpg
```

在 `moon.pkg` 中导入 `cfpg` 与 `cfcore/socket`：

```
import {
  "3tieto/cfpg" @cfpg,
  "3tieto/cfcore/socket" @socket,
}
```

## 快速示例

连接数据库并执行带类型参数和事务的查询：

```moonbit
let client = @cfpg.connect(
  "127.0.0.1",
  port=5432,
  database="demo",
  user=Some("demo"),
  password=Some("secret"),
  tls=@socket.TlsMode::StartTls,
  connect_timeout_ms=5000,
  timeout_ms=5000,
) catch {
  @cfpg.PgServerError(err) => return "PG_SERVER_ERROR: \{err.message} (\{err.code})"
  @cfpg.PgAuthError(msg) => return "PG_AUTH_ERROR: \{msg}"
  @cfpg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: \{msg}"
  @cfpg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: \{msg}"
}
defer client.close()

client.begin()
let result = client.query(
  "SELECT $1::text AS name, $2::int AS n, $3::text AS missing",
  params=[@cfpg.text("你好"), @cfpg.int(42L), @cfpg.null()],
)
client.commit()
```

关闭连接时，`client.close()` 会先向服务端发送完整的 5 字节 Wire v3 Terminate 帧，再关闭底层套接字。

## 核心能力说明

- 连接与注入：`connect` 适用于生产连接；`connect_with` 允许传入自定义 `&@socket.Transport`；`PgClient::from_transport` 便于对已握手通道执行查询与解码测试。
- 认证协议：支持无密码信任、Cleartext、MD5（纯 MoonBit 实现）以及 SCRAM-SHA-256（基于宿主 WebCrypto 与 `crypto_normalize`）。
- 查询与事务：带参数查询自动走 Extended Query（Parse / Bind / Describe / Execute / Sync），无参数走 Simple Query，防止 SQL 注入；提供 `begin`、`commit`、`rollback` 及 `in_transaction()` 状态读取。
- 类型映射与错误：`PgParam` 支持 `null`、`text`、`int`、`float`、`boolean`、`bytes`；结果通过 `PgValue::as_text/as_int/as_float/as_bool/as_bytes` 转换，并支持 `set_type_decoder` 注册自定义 OID 解码器；`PgServerError(PgError)` 解析 SQLSTATE、detail、hint、constraint、table 与 column。

## 宿主胶水与代码生成

运行时需确保宿主提供 `3tieto/cfcore` 所需的 `env.socket_*` 与 `env.crypto_*` 导入（参考 `src/worker/socket.js`、`src/worker/crypto.js` 与 `src/worker/wasm.js`）。

常用 PostgreSQL 类型 OID 与错误字段标签定义在 `tool/pg_types.json`，由脚本生成到 `cfpg/type_generated.mbt`：

```sh
bun tool/gen_pg_types.mjs
bun tool/gen_pg_types.mjs --check
```

## 测试

在仓库根目录执行静态检查与单元测试：

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfpg
```

单元测试包含报文编码、`FrameDecoder` 逐字节分片、`MockPgTransport` 查询/错误捕获，以及二进制 `int8` / `float8` 与 `Terminate` 帧回归验证。

## 许可证

MIT，见仓库根目录 `LICENSE`。
