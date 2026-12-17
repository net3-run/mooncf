# 04 MoonBit 传输层 src/socket

目标：协议层只依赖 `Transport` 抽象。

- 新建 `src/socket/moon.pkg`、`transport.mbt`、`codec.mbt`、`cf.mbt`。
- 定义 `Transport` trait：`write(BytesView)`、`read() -> Bytes?`、`start_tls()`、`close()`、`is_closed()`、`set_timeout(ms)`。
- `codec.mbt`：`bytes_to_latin1` / `latin1_to_bytes`，要求 0..255 往返无损。
- `cf.mbt`：声明 `env.socket_*` 导入与 `Handle` 外部类型，封装 `connect`。
- 将旧 `src/tcp` 示例迁移为基于 `CfTransport` 的实现，保留 `tcp_exchange` 导出兼容。

验收：`/tcp` 现有测试全部通过；新增二进制字节（含 0x00、0xFF、中文）往返测试。
