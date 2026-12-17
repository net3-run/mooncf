# 11 Valkey 命令生成脚本

目标：`tool/gen_valkey.mjs` 从命令定义生成 MoonBit 命令层。

- 读取 Valkey 官方命令 JSON 目录（参数指定路径）或内置精简 JSON。
- 生成 `src/valkey/cmd_generated.mbt`：命令名常量、参数数组构造辅助函数、常用命令封装。
- 生成文件头标注 `GEN BY tool/gen_valkey.mjs`。
- 支持 `--check`，生成结果与已提交文件不一致时退出非零。
- 脚本写单元测试或校验命令，确保重复运行结果稳定（确定性排序）。

验收：新生成的 MoonBit 文件可编译；`--check` 在干净仓库返回 0。
