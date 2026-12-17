# 04 MoonBit 传输层 src/socket

目标：协议层只依赖 `Transport` 抽象。

- [x] 新建 `src/socket/moon.pkg`、`transport.mbt`、`codec.mbt`、`cf.mbt`。
- [x] 定义 `Transport` trait：`write`、`read`、`start_tls`、`close`、`is_closed`、`set_timeout`。
- [x] `codec.mbt` 实现 `bytes_to_latin1` / `latin1_to_bytes`，覆盖 0..255 全字节与内嵌 NUL。
- [x] `cf.mbt` 声明 `env.socket_*` 导入与 `Handle` 外部类型，封装 `CfTransport`、`connect`。
- [x] 旧 `src/tcp` 迁移为基于 `@socket`，保留 `tcp_exchange` 导出兼容。
- [x] `src/worker/wasm.js`、`workerd.capnp`、`dist.js` 接入 `socket.js` 与 `bytes.js`。
- [x] MoonBit 单元测试 2 项 + JS 字节桥 4 项通过；`./test.js` 12 项全部通过。

验收：`/tcp` 现有测试通过，二进制字节经真实 workerd 连接往返无损。
