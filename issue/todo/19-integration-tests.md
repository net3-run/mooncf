# 19 本地集成测试

目标：连接真实 PostgreSQL 与 Valkey。

- 使用现有 Docker 容器或 `docker/compose.yaml` 启动 PostgreSQL 与 Valkey。
- 新建 `test/pg.test.js`、`test/valkey.test.js`、`test/cache.test.js`。
- 用例：认证失败、TLS 升级、参数化查询、类型往返、事务回滚、pipeline、MULTI/EXEC、scan、大值二进制往返。
- 集成进 `./test.js`，未启动服务时明确 skipped 而不是静默通过。

验收：本机 Docker 服务运行时全部通过；线上部署验证用例复用 `lib/cases.js` 结构。
