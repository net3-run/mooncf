# 19 本地集成测试

目标：连接真实 PostgreSQL 与 Valkey。

- [x] 新建 `test/workerd-server.js` 共享 workerd 启停与断言工具。
- [x] 新建 `test/valkey.test.js`：ping/KV/集合类/Pipeline+事务/连接错误。
- [x] 新建 `test/pg.test.js`：SCRAM 认证、参数化类型往返、Bytea、事务回滚与提交、42P01 错误、错误密码 28P01、连接错误。
- [x] 新建 `test/cache.test.js`：Redis miss -> PG 回源 -> 回写缓存 -> Redis hit。
- [x] `./test.js` 接入集成测试，服务未启动时明确记录 skipped 且不误报失败；可通过 `VALKEY_HOST/PORT`、`PG_HOST/PORT/PG_DATABASE/PG_USER/PG_PASSWORD` 配置。
- [x] 本地 Redis（22100）与 PostgreSQL 19（25432，scram-sha-256）实测全部通过。

验收：`./test.js` 19 项全部通过。
