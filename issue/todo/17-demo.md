# 17 演示代码与 Worker 路由

目标：展示真实使用体验。

- 新建 `src/demo/moon.pkg`、`pg_demo.mbt`、`valkey_demo.mbt`、`cache_demo.mbt`。
- 根 `src/app.mbt` 导出：`pg_demo`、`valkey_demo`、`cache_demo`，参数从环境绑定读取。
- `src/worker/index.js` 新增 `/pg?name=...`、`/valkey`、`/cache?key=...` 路由。
- workerd 配置与部署脚本增加 `PG_*`、`VALKEY_*` 绑定/环境变量说明。
- 演示代码尽量短，突出人体工学：一次连接、直接 await 风格的查询与命令。

验收：本地 `workerd` 连接 Docker 中的 PostgreSQL 与 Valkey，三个路由均返回预期 JSON。
