# 14 PG 响应解码与 OID 类型

目标：把后端消息解码成 MoonBit 值。

- 新建 `src/pg/decode.mbt`、`type.mbt`。
- 解析：`Authentication*`、`ParameterStatus`、`BackendKeyData`、`ReadyForQuery`、`RowDescription`、`DataRow`、`CommandComplete`、`EmptyQueryResponse`、`ErrorResponse`、`NoticeResponse`、`NotificationResponse`、`ParseComplete`/`BindComplete`/`NoData`。
- 类型：`PgValue` 枚举（Null/Bool/Int/Int64/Float/Text/Bytes/Json）或按 OID 解码，支持自定义 type map。
- 常见 OID：Bool 16、Bytea 17、Int8 20、Int2 21、Int4 23、OID 26、Float4 700、Float8 701、Text/Varchar/Json/Jsonb/Numeric 等。
- 错误：`PgError` 包含 message、SQLSTATE、detail、hint、constraint、table、column。
- 单元测试：合法/畸形 DataRow、Bytea hex、空值、错误字段解析。

验收：查询 `SELECT $1::int, $2::text, $3::bool, $4::bytea, NULL::text` 解码结果正确。
