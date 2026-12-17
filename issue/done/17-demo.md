# 17 演示代码与 Worker 路由

目标：展示真实使用体验。

- [x] 新建 `src/demo/moon.pkg`、`valkey_demo.mbt`、`pg_demo.mbt`、`cache_demo.mbt`。
- [x] 根 `src/app.mbt` 收敛为薄导出层，仅转发到 `@demo`。
- [x] 路由：`/valkey`（KV 流程）、`/valkey-ping`、`/valkey-kv`、`/valkey-collections`、`/valkey-pipeline`、`/pg`、`/cache`。
- [x] `cache_demo` 串联 Valkey 命中、PostgreSQL 回源、回写 300 秒缓存；Valkey 与 PG 客户端处于同一 MoonBit async 流程。
- [x] workerd 实测全部路由通过；`/cache` 首次 `hit=false|source=pg`，二次 `hit=true|source=valkey`。

验收：三个核心演示路由 `/pg`、`/valkey`、`/cache` 在本地 PostgreSQL + Redis 上返回预期结果。
