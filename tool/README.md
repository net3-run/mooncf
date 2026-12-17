# tool

代码生成脚本目录。

- `gen_valkey.mjs`：根据 `tool/valkey_commands.json` 生成 `cfvk/cmd_generated.mbt`（Valkey 命令令牌与构造器）。
- `gen_pg_types.mjs`：根据 `tool/pg_types.json` 生成 `cfpg/type_generated.mbt`（PostgreSQL OID 与错误字段常量）。

约定：

1. 生成文件头部注明 `GEN BY tool/<script>`，不手工修改。
2. 脚本只依赖 Bun 标准库，支持离线运行。
3. 脚本支持 `--check`，在 CI 或 `./test.js` 中检测生成文件是否与脚本输出一致。
4. 输出路径默认为拆分后的模块目录（`cfvk/`、`cfpg/`），可用 `--input` / `--output` 覆盖。
