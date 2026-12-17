# 05 RESP 编解码基础类型

目标：定义二进制安全的 RESP 值模型与命令编码。

- 新建 `src/valkey/moon.pkg`、`resp.mbt`、`encode.mbt`。
- `Resp` 枚举：SimpleString、BulkString、Integer、Double、Bool、Null、Array、Map、Set、Error、Verbatim、BlobError、Push。
- 编码命令数组：支持 `String`、`Bytes`、整数参数，使用 `Buffer` 预计算长度，一次分配。
- 单元测试：空数组、嵌套数组、二进制字节、UTF-8 中文、超长参数。

验收：编码结果与参考实现的 RESP 字节流逐字节一致。
