# cfpg

`3tieto/cfpg` 是面向 Cloudflare Workers / `workerd` 的 PostgreSQL Wire Protocol v3 客户端模块，根包即 `3tieto/cfpg`（导入别名 `@cfpg` 或 `@pg`）。

## 安装

```sh
moon add 3tieto/cfpg
```

```
import {
  "3tieto/cfpg" @cfpg,
  "3tieto/cfcore/socket" @socket,
}
```

## 功能

- 连接握手：`SSLRequest`、`StartupMessage`、`CleartextPassword`、`MD5Password`、`SCRAM-SHA-256`（含 SASLprep 归一化与宿主 WebCrypto）。
- 查询：`query`（Extended Query 参数化）、`exec`、`query_one`、`query_scalar`、`begin`/`commit`/`rollback`。
- 类型：`@cfpg.text/int/float/boolean/bytes` 参数；`PgValue::as_text/as_int/as_float/as_bool/as_bytes` 与自定义 `set_type_decoder`。
- 错误：`PgClientError` 分 `PgAuthError`/`PgServerError(PgError)`/`PgTransportError`/`PgProtocolFailure`，服务端错误携带 SQLSTATE、detail、hint、constraint、table、column。
- 生成文件：`type_generated.mbt` 由 `tool/gen_pg_types.mjs` 从 `tool/pg_types.json` 生成。

## 示例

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
  @cfpg.PgServerError(err) => return "PG_SERVER_ERROR: " + err.message
  @cfpg.PgAuthError(msg) => return "PG_AUTH_ERROR: " + msg
  @cfpg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: " + msg
  @cfpg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: " + msg
}
defer client.close()
let result = client.query(
  "SELECT $1::text AS name, $2::int AS n",
  params=[@cfpg.text("你好"), @cfpg.int(42L)],
)
```

公开 API 为 MoonBit `async fn`，在 Worker 导出中通过 `@rt.run_noraise(() => { ... })` 驱动。

## 宿主胶水依赖

`cfpg` 依赖 `3tieto/cfcore` 的 `socket` 与 `crypto` 子包，需要宿主提供 `env.socket_*`（`cloudflare:sockets`）与 `env.crypto_*`（WebCrypto）导入，参考仓库 `src/worker/socket.js`、`src/worker/crypto.js`、`src/worker/bytes.js` 与 `src/worker/wasm.js`。

## 测试

```sh
moon test --target wasm-gc -C cfpg
```

仓库根目录 `./test.js` 会在本地 PostgreSQL 可用时运行真实集成测试。

MIT License.
