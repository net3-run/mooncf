# 16 PG 类型生成脚本

目标：`tool/gen_pg_types.mjs` 生成 OID 与错误码常量。

- 输出 `src/pg/type_generated.mbt`：OID 常量、错误字段 tag 常量。
- 生成文件头标注脚本路径，支持 `--check`。
- `src/pg/type.mbt` 引用生成常量，禁止散落魔术数字。

验收：生成文件可编译，`bun tool/gen_pg_types.mjs --check` 通过。
