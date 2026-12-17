# 18 MoonBit 单元测试补齐

目标：协议层纯函数有完整单元测试。

- [x] 42+ 项 MoonBit 单元测试（当前 46 项）：`rt`、`socket`、`valkey` 编码/解码/握手/生成器、`pg` 编码/解码/MD5/Base64/认证/客户端辅助。
- [x] 覆盖编码字节快照、拆包/粘包、异常帧、空值、二进制安全、MD5/Base64 固定向量、OID 解码、命令 tag 解析。
- [x] `./test.js` 新增 `moon-unit-tests`、`bytes-bridge-tests`、生成文件 `--check` 步骤。
- [x] 新增 `ResultSet::empty` 便于测试与构造。

验收：`./test.js` 16 项全部通过（含 46 项 MoonBit 单测与生成文件漂移检查）。
