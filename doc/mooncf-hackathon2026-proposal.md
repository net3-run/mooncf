# 项目申报书

## 1. 项目名称

`mooncf`：基于 Cloudflare `connect()` 的 MoonBit `wasm-gc` PostgreSQL / Redis 连接库

## 2. 项目简介

在 Cloudflare Workers 及本地运行时 `workerd` 中，用 `cloudflare:sockets` 的 `connect()` 建立 TCP 连接，结合 JSPI 与 JS String Builtins，为 MoonBit `wasm-gc` 封装可直接使用的 PostgreSQL（Wire Protocol v3）与 Redis（RESP2 / RESP3）客户端。

底层验证已完成：MoonBit `wasm-gc` 经 `moon-wasm-opt` 压缩后为 4.0 KB（Brotli 1.8 KB），跑通零拷贝 Unicode 字符串传递、JSPI 异步 `fetch` 与出站 TCP 读写，本地 12 项测试全部通过，线上示例运行在 <https://mooncf-app.5kk.workers.dev>。

## 3. 项目方向与通用性

- 项目方向：工具库（网络协议与数据库客户端）。
- 通用性：代码分两层。JS 侧只保留 `connect()`、TLS 升级与 JSPI 字节读写；MoonBit 侧实现协议编解码、状态机与客户端 API。协议解析不依赖 Cloudflare 运行时，替换底层字节读写接口即可用于 Native 或 WASI；在 Workers 上可直连自建 PostgreSQL、Cloudflare Hyperdrive、Neon 及 Redis / Valkey。

## 4. 预期使用场景

1. Worker 中读写 Redis：直连 Redis / Valkey，用于登录态读取、计数限流（`INCR` / `EXPIRE`）、黑名单判断，并用 Pipeline 在单次往返内发送多条命令。
2. Worker 中查询和写入 PostgreSQL：连接自建 PostgreSQL 或 Cloudflare Hyperdrive，发送 `SSLRequest` 后经 `socket.startTls()` 升级 TLS，完成参数化 SQL 查询与事务提交，直接取得解码后的字段值。
3. 同一请求中串联缓存与数据库：在同一个 `wasm-gc` 模块内顺序执行，先查 Redis，未命中再查 PostgreSQL 并写回缓存，由 JSPI 处理挂起与恢复，无需多层回调。
4. 复用 TCP 字节流模式扩展其他协议：`connect()` + `startTls()` + JSPI 的桥接方式可用于 MySQL、SMTP、MQTT 等基于 TCP 的协议库。

## 5. 拟实现的核心功能

- 字节流传输层（`src/socket`、`src/worker/tcp.js`）：将单次文本请求改为可复用的长连接二进制读写（`Bytes` / `Uint8Array`），支持 `secureTransport: "off" | "on" | "starttls"`、`socket.startTls()`、超时与连接关闭。
- Redis 客户端（`src/redis`）：实现 RESP2 / RESP3 编解码与流式解析，处理 TCP 分包与粘包；支持 `AUTH` / `HELLO`、`GET` / `SET` / `DEL` / `EXPIRE` / `HGET` / `HSET` / `LPUSH` / `ZADD` 等命令、Pipeline 批量请求及 `MULTI` / `EXEC` 事务。
- PostgreSQL 客户端（`src/pg`）：实现 Wire Protocol v3，包含 `SSLRequest`、`StartupMessage`、Cleartext / MD5 / SCRAM-SHA-256 认证、`Simple Query` 与 `Extended Query`（`Parse` / `Bind` / `Execute` / `Sync`）参数化查询、`BEGIN` / `COMMIT` / `ROLLBACK` 事务、常见 OID 类型解码与服务端错误解析。
- 测试与打包：编写纯 MoonBit 协议编解码单元测试（`moon test`），补充本地 `workerd` 连接真实 PostgreSQL / Redis 容器的集成测试，并整理包结构便于其他项目依赖。

## 6. 是否为原创项目、移植项目或参考已有开源项目

原创项目。

## 7. 移植与开源参考说明

本项目为原创项目，非移植项目。协议实现依据 PostgreSQL Wire Protocol v3 与 Redis RESP2 / RESP3 公开规范；本地运行和测试依赖 `cloudflare/workerd`（Apache-2.0 协议，<https://github.com/cloudflare/workerd>）与 MoonBit 工具链。

## 8. GitHub 仓库链接

<https://github.com/net3-run/mooncf>

仓库已公开并包含可运行基线。后续将补充开源许可证，并按「字节流传输层 → Redis 客户端 → PostgreSQL 客户端 → 集成测试与文档」的顺序持续提交不少于 10 个有效 commits。
