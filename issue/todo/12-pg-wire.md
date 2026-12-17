# 12 PG 帧解析与请求编码

目标：PostgreSQL Wire Protocol v3 基础编解码。

- 新建 `src/pg/moon.pkg`、`wire.mbt`、`encode.mbt`。
- 帧解析器：5 字节头 `tag + int32 length`，支持任意拆包与多帧粘包，长度上下界校验。
- 编码：`SSLRequest`、`StartupMessage`（user/database/client_encoding/bytea_output）、`Simple Query`。
- Extended Query：`Parse` + `Bind` + `Describe` + `Execute` + `Sync`，参数支持 null/文本/二进制/Bool/Int/Double，SQL 文本参数化。
- 单元测试：字节级快照、拆分 feed、参数个数、二进制参数、65535 参数上限。

验收：编码输出与 PostgreSQL 协议规范及参考 JS 实现一致。
