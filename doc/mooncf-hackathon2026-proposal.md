# 项目申报书

## 1. 项目名称

`mooncf` —— 基于 Cloudflare `connect()` 的 MoonBit `wasm-gc` PostgreSQL / Redis 连接库

## 2. 项目简介

在 Cloudflare Workers（及本地运行时 `workerd`）里，通过 `cloudflare:sockets` 提供的 `connect()` 建立 TCP 连接，配合 JSPI 和 JS String Builtins，为 MoonBit `wasm-gc` 封装可直接使用的 PostgreSQL（Wire Protocol v3）与 Redis（RESP2 / RESP3）客户端。

仓库已完成底层验证：MoonBit `wasm-gc` 经 `moon-wasm-opt` 压缩后为 4.0 KB（Brotli 1.8 KB），已跑通零拷贝 Unicode 字符串传递、JSPI 异步 `fetch` 与出站 TCP 读写，本地 12 项测试全部通过，线上示例运行在 <https://mooncf-app.5kk.workers.dev>。

## 3. 项目方向，通用性说明

- **项目方向**：工具库（网络协议与数据库客户端）。
- **通用性说明**：代码拆成两层。JS 侧只保留 `connect()`、TLS 升级与 JSPI 字节读写胶水；MoonBit 侧实现协议编解码、状态机与客户端 API。协议解析本身不绑定 Cloudflare 运行时，后续替换底层字节读写接口即可复用到 Native 或 WASI；在 Workers 上则可直连自建 PostgreSQL、Cloudflare Hyperdrive、Neon 及 Redis / Valkey。

## 4. 预期使用场景

1. **Worker 中直接读写 Redis**：在请求入口直连 Redis / Valkey，做登录态读取、计数限流（`INCR` / `EXPIRE`）或黑名单判断，并用 Pipeline 在一次往返内发出多条命令。
2. **Worker 中查询与写入 PostgreSQL**：连接自建 PostgreSQL 或 Cloudflare Hyperdrive，先发送 `SSLRequest` 再通过 `socket.startTls()` 升级 TLS，完成参数化 SQL 查询与事务提交，在 MoonBit 里直接取得解码后的字段值。
3. **同一请求中串联缓存与数据库**：在同一个 MoonBit `wasm-gc` 模块里按普通顺序先查 Redis、未命中时查 PostgreSQL 再写回缓存，由 JSPI 负责底层挂起与恢复，不需要拆成多层回调。
4. **复用 TCP 字节流模式扩展其他协议**：`connect()` + `startTls()` + JSPI 的二进制流桥接方式不限于 PG 和 Redis，可直接沿用到 MySQL、SMTP、MQTT 等其他基于 TCP 的协议库。

## 5. 拟实现的核心功能

- **字节流传输层（`src/socket` 与 `src/worker/tcp.js`）**：把当前单次文本请求改成可复用的长连接二进制读写（`Bytes` / `Uint8Array`），支持 `secureTransport: "off" | "on" | "starttls"`、`socket.startTls()`、超时与连接关闭。
- **Redis 客户端（`src/redis`）**：实现 RESP2 / RESP3 编解码与流式解析（处理 TCP 分包与粘包），支持 `AUTH` / `HELLO`、`GET` / `SET` / `DEL` / `EXPIRE` / `HGET` / `HSET` / `LPUSH` / `ZADD` 等常用命令、Pipeline 批量请求及 `MULTI` / `EXEC` 事务。
- **PostgreSQL 客户端（`src/pg`）**：实现 Wire Protocol v3，包含 `SSLRequest`、`StartupMessage`、Cleartext / MD5 / SCRAM-SHA-256 认证、`Simple Query` 与 `Extended Query`（`Parse` / `Bind` / `Execute` / `Sync` 参数化查询）、`BEGIN` / `COMMIT` / `ROLLBACK` 事务、常见 OID 类型解码和服务端错误解析。
- **测试与打包**：编写纯 MoonBit 协议编解码单元测试（`moon test`），补充本地 `workerd` 连接真实 PostgreSQL / Redis 容器的集成测试，并整理包结构方便其他项目依赖。

## 6. 是否为原创项目、移植项目或参考已有开源项目

原创项目。

## 7. 移植与开源参考说明

本项目为原创项目，非移植项目。协议实现依据 PostgreSQL Wire Protocol v3 与 Redis RESP2 / RESP3 公开规范；本地运行和测试依赖 `cloudflare/workerd`（Apache-2.0 协议，<https://github.com/cloudflare/workerd>）与 MoonBit 工具链。

## 8. GitHub 仓库链接

<https://github.com/net3-run/mooncf>

仓库已公开并包含可运行基线。接下来会补充开源许可证，并按「字节流传输层 → Redis 客户端 → PostgreSQL 客户端 → 集成测试与文档」的顺序持续提交不少于 10 个有效 commits。
