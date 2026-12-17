# 11 Valkey 命令生成脚本

目标：`tool/gen_valkey.mjs` 从命令定义生成 MoonBit 命令层。

- [x] 新建 `tool/valkey_commands.json`（51 条常用命令的精简定义）与 `tool/gen_valkey.mjs`。
- [x] 生成 `src/valkey/cmd_generated.mbt`：`CMD_*` 常量、`args_*` Pipeline 友好参数构造器、`command_names` 表。
- [x] 支持 text/int/float 标量参数与 texts/ints/text_pairs/zadds 重复参数。
- [x] 输出确定性排序，头部标注 `GEN BY tool/gen_valkey.mjs , DON'T EDIT`。
- [x] 支持 `--input`、`--output`、`--check`；`--check` 在干净仓库返回 0。
- [x] 单元测试验证生成构造器编码结果与常量表。

验收：`bun tool/gen_valkey.mjs --check` 通过，生成文件可编译，`moon test --target wasm-gc` 21 项通过。
