# 07 Valkey 握手与连接生命周期

目标：`@valkey.connect` 完成建连与 RESP3 协商。

- [x] 新建 `src/valkey/client.mbt`，`Client` 持有 `CfTransport`、增量解码器与回复队列。
- [x] 配置：host、port、username/password、database、tls、connect_timeout_ms、timeout_ms、client_name。
- [x] 发送 `HELLO 3`，可选 `AUTH`、`SETNAME`，校验返回 Map；可选 `SELECT db`。
- [x] 提供 `cmd`、`cmd_text`、`close`、`is_closed`、`take_pushes`，服务端 Error/BlobError 转 `ValkeyError`。
- [x] API 为 `async fn`，根演示入口经 `@rt.run_noraise` 驱动。
- [x] 单元测试 3 项覆盖 HELLO 参数编码；workerd 实测 `valkey-ping` 返回 `PONG`，连接失败返回结构化 `VALKEY_ERROR`。

验收：本地 Redis/Valkey `PING` 经真实 `cloudflare:sockets` 返回 `PONG`。
