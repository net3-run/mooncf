# 15 PG 客户端查询与事务

目标：完成人体工学的 `@pg` 客户端。

- 新建 `src/pg/client.mbt`。
- `connect(host, port, database, opts)`：可选 TLS（先 `SSLRequest` 再 `startTls`）、认证、启动握手、错误与超时。
- `query(sql, params)` 返回列与行（`ResultSet { columns, rows }`），`exec` 返回受影响行数。
- 简化模板或参数数组 API，避免注入；提供 `query_one`、`query_scalar` 便利方法。
- 事务：`begin`/`commit`/`rollback` 或 `transaction(fn)`。
- 通知与 notice 回调，连接关闭与状态检查。

验收：真实 PostgreSQL 完成建表、参数化插入、查询、事务回滚、错误恢复。
