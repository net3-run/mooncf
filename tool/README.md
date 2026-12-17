# tool

代码生成脚本目录。

- `gen_valkey.mjs`：生成 `src/valkey/cmd_generated.mbt`。
- `gen_pg_types.mjs`：生成 `src/pg/type_generated.mbt`。

约定：

1. 生成文件头部注明 `GEN BY tool/<script>`，不手工修改。
2. 脚本只依赖 Bun 标准库，支持离线运行。
3. 脚本支持 `--check`，在 CI 或 `./test.js` 中检测生成文件是否与脚本输出一致。
