# 18 MoonBit 单元测试补齐

目标：协议层纯函数有完整单元测试。

- `src/rt`、`src/socket`、`src/valkey`、`src/pg` 各自 `*_test.mbt`。
- 覆盖：编码字节快照、拆包/粘包、异常帧、空值、二进制安全、SCRAM 固定向量、OID 解码。
- 为关键解析循环添加模糊/随机切片测试。
- `./test.js` 增加 `moon test --target wasm-gc` 步骤。

验收：`moon test --target wasm-gc` 全绿，`./test.js` 汇总包含单元测试结果。
