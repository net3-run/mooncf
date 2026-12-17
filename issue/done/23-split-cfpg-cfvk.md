# 23 拆分独立 cfpg 与 cfvk 模块

目标：PostgreSQL 与 Valkey 各自成为可单独发布与依赖的模块，不再寄居在根模块 `src/` 下。

- [x] 建立 `cfpg/`（`3tieto/cfpg`，根包即 `@cfpg`）并迁移 `src/pg`。
- [x] 建立 `cfvk/`（`3tieto/cfvk`，根包即 `@cfvk`）并迁移 `src/valkey`。
- [x] 根模块 `3tieto/mooncf` 只保留演示、Worker 与基线示例，并通过 `moon.work` 工作区依赖 cfcore/cfpg/cfvk。
- [x] 更新 `tool/gen_pg_types.mjs`、`tool/gen_valkey.mjs` 的默认输出路径（`cfpg/type_generated.mbt`、`cfvk/cmd_generated.mbt`）。
- [x] 更新黑盒测试中的自包引用（`@pg.` -> `@cfpg.`、`@valkey.` -> `@cfvk.`）。
- [x] `moon test --target wasm-gc` 46 项通过，`./test.js` 19 项全部通过（含真实 PG/Valkey/缓存集成）。

验收：`moon test --target wasm-gc` 全通过，`./test.js` 包含真实 PG/Valkey/缓存集成测试全部通过。
