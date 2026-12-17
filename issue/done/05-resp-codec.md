# 05 RESP 编码与基础类型

目标：定义二进制安全的 RESP3 值模型与命令编码。

- [x] 新建 `src/valkey/moon.pkg`、`resp.mbt`、`encode.mbt`。
- [x] `Resp` 枚举覆盖 RESP3：Simple/Bulk/Int/Double/Bool/Null/Array/Map/Set/Error/BlobError/Verbatim/Push/Big。
- [x] `Arg` 支持 Text/Bin/Int/Bool/Float，文本按 UTF-8 编码、二进制原样发送。
- [x] 命令与 Pipeline 编码一次写入 Buffer，支持中文与内嵌 NUL/0xFF。
- [x] 单元测试 5 项覆盖 GET、UTF-8 字节长度、二进制、整数布尔空命令、Pipeline。

验收：编码结果与 RESP3 规范逐字节一致；本项目 Valkey 仅支持 RESP3。
