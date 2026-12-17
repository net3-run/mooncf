# 08 Valkey 核心 KV 命令

目标：常用 KV 命令人体工学封装。

- [x] 在 `src/valkey/cmd.mbt` 实现：`ping`、`echo`、`get`、`get_bytes`、`set`、`set_bytes`、`setnx`、`del`、`del_one`、`exists`、`expire`、`pexpire`、`ttl`、`pttl`、`incr`、`incr_by`、`decr`、`decr_by`、`mget`、`mget_bytes`、`mset`、`strlen`、`append`、`getset`。
- [x] 返回值类型明确：`String?`、`Bytes?`、`Int64`、`Bool`、`Array[String?]`。
- [x] 文本与二进制入口分离；SET 支持 EX/PX/NX/XX/KEEPTTL/GET。
- [x] workerd 实测 `/valkey-kv`：`get=hello 你好|incr=1|incrby=42|ttl_positive=true|setnx=false|mget=1,2,<nil>|del=true`。

验收：本地 Redis/Valkey 真实连接下 KV 全流程通过。
