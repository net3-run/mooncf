# 08 Valkey 核心 KV 命令

目标：常用 KV 命令人体工学封装。

- 在 `src/valkey/cmd.mbt` 实现：`get`、`get_bytes`、`set`（EX/PX/NX/XX/GET 选项）、`setnx`、`del`、`exists`、`expire`、`ttl`、`pttl`、`incr`、`incr_by`、`decr`、`decr_by`、`mget`、`mset`、`ping`、`echo`。
- 返回值类型明确：`String?`、`Int64`、`Bool`、`Array[String?]`。
- 文本与二进制两个入口，文本入口做 UTF-8 解码。
- 单元测试覆盖编码与返回值转换；集成测试覆盖真实服务。

验收：每条命令有单元测试，常用路径在 demo 中可读性良好。
