# 03 JS 侧 connect() 长连接胶水

目标：把 `cloudflare:sockets` 封装成可复用长连接句柄。

- 新建 `src/worker/socket.js`。
- 实现句柄：`connect`、`write`、`read`、`startTls`、`close`、`timedOut`。
- `connect` 支持 `secureTransport: "off" | "on" | "starttls"` 与连接超时。
- 读取返回 Uint8Array，处理空块与 EOF；写入支持并发排队或串行锁。
- 二进制字符串桥接：JS 侧 `charsToBytes` 与 `bytesToChars`，分块避免调用栈溢出。
- `close()` 释放 reader/writer 并关闭 socket。

验收：本地 workerd 用 echo 服务验证连接、读写、关闭；错误信息结构化。
