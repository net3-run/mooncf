# 07 Valkey 握手与连接生命周期

目标：`@valkey.connect` 完成建连与 RESP3 协商。

- 新建 `src/valkey/client.mbt`。
- 配置：host、port、username/password、database、tls、timeout、client name。
- 发送 `HELLO 3`，可选 `AUTH`、`SETNAME`，`SELECT db`；校验返回 Map。
- 提供 `cmd`、`cmd_text`、`close`、`is_closed`，并处理 `BlobError`/`Error`。
- API 使用 `async fn`，在 `src/rt` 上运行。

验收：连接本地 Valkey 或 Redis 成功，`PING` 返回 PONG，错误密码返回结构化错误。
