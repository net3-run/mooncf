# 12 PG 帧解析与请求编码

目标：PostgreSQL Wire Protocol v3 基础编解码。

- [x] 新建 `src/pg/moon.pkg`、`wire.mbt`、`encode.mbt`。
- [x] `FrameDecoder` 增量解析 5 字节头 `tag + int32 big-endian length`，支持任意拆包与多帧粘包，校验长度上下界。
- [x] 编码：`SSL_REQUEST`、`StartupMessage`（user/database/client_encoding/bytea_output/extra）、Simple Query、Close。
- [x] Extended Query：Parse + Bind + Describe portal + Execute + Sync，参数支持 Null/Text/Int/Float/Bool/Binary，二进制参数带 OID 17 与 format 1。
- [x] 单元测试 7 项覆盖 SSL、Startup 布局、Simple、Extended 无参/二进制、帧编码、逐字节拆分与非法长度。

验收：`moon test --target wasm-gc` 29 项通过；编码与 PostgreSQL v3 规范一致。
