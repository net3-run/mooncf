# 16 PG 类型生成脚本

目标：`tool/gen_pg_types.mjs` 生成 OID 与错误码常量。

- [x] 新建 `tool/pg_types.json` 与 `tool/gen_pg_types.mjs`。
- [x] 生成 `src/pg/type_generated.mbt`：17 个 `OID_*` 常量与 9 个 `ERR_FIELD_*` 字节常量。
- [x] `decode.mbt` 删除手写 OID 常量，错误字段解析改用生成常量。
- [x] 支持 `--input`、`--output`、`--check`。

验收：`bun tool/gen_pg_types.mjs --check` 通过，生成文件可编译，`moon test --target wasm-gc` 42 项通过。
