# 03 JS 侧 connect() 长连接胶水

目标：把 `cloudflare:sockets` 封装成可复用长连接句柄。

- [x] 新建 `src/worker/socket.js` 与 `src/worker/bytes.js`。
- [x] 实现句柄：`socketConnect`、`socketWrite`、`socketRead`、`socketStartTls`、`socketClose`、`socketSetTimeout`、`socketError`。
- [x] 支持 `secureTransport: "off" | "on" | "starttls"`、连接/读/写超时、读写串行化锁。
- [x] 二进制字符串桥接使用分块 `String.fromCharCode` 与 `charCodeAt`，覆盖 0..255 全字节。
- [x] `test/bytes.test.js` 4 项测试通过。

验收：JS 侧胶水与字节桥接完成；由 04 的 MoonBit 传输层与 workerd 集成测试验证真实连接。
