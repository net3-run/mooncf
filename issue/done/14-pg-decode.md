# 14 PG 响应解码与 OID 类型

目标：把后端消息解码成 MoonBit 值。

- [x] 新建 `src/pg/decode.mbt`。
- [x] 解析 Authentication、ParameterStatus、BackendKeyData、ReadyForQuery、RowDescription、DataRow、CommandComplete、ErrorResponse、Notice、Notification、ParameterDescription。
- [x] `PgValue` 支持 Null/Bool/Int/Float/Text/Bytes，按 OID 解码 Bool/Bytea/Int2/Int4/Int8/OID/Float4/Float8 等，支持自定义 type map。
- [x] `PgError` 包含 severity、SQLSTATE、message、detail、hint、constraint、table、column。
- [x] 单元测试覆盖认证帧、RowDescription + DataRow、Bytea hex、Bool、ErrorResponse、ParameterStatus/BackendKey/Notification。

验收：真实 PostgreSQL 查询 `SELECT $1::text, $2::int, $3::bool, $4::bytea, NULL::text, $5::float8` 解码结果正确（见 15 集成验证）。
