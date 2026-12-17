# 15 PG 客户端查询与事务

目标：完成人体工学的 `@pg` 客户端。

- [x] 新建 `src/pg/client.mbt`，`PgClient` 持有 `CfTransport`、`FrameDecoder`、类型映射、notice/notification 队列。
- [x] `connect` 支持 user/password/database、TLS `Off`/`On`/`StartTls`（SSLRequest + start_tls）、connect/command timeout、application_name。
- [x] 握手处理 Cleartext / MD5 / SCRAM-SHA-256 与 AuthOk/ReadyForQuery，错误映射为 `PgServerError`/`PgAuthError`/`PgTransportError`/`PgProtocolFailure`。
- [x] `query`（参数化 Extended Query 与无参 Simple Query）、`exec`（CommandComplete 受影响行数）、`query_one`、`query_scalar`、`begin`/`commit`/`rollback`、`close`。
- [x] `ResultSet` 提供 `column_index`、`get`、`row_count`、`column_names`。
- [x] workerd 实测 PostgreSQL 19（SCRAM）：类型往返、Rollback/Commit、42P01 错误解析全部正确；错误密码返回 `28P01`。

验收：本地 PostgreSQL 真实连接查询、事务与错误恢复通过。
