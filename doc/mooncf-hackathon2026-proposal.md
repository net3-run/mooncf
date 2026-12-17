# 2026 MoonBit 黑客松项目申报书

## 1. 项目名称

`mooncf` —— 基于 Cloudflare `connect()` 的 MoonBit `wasm-gc` PostgreSQL / Redis 原生连接库

## 2. 项目简介

`mooncf` 面向 Cloudflare Workers 及其开源运行时 `workerd`，基于 `cloudflare:sockets` 的 `connect()`、WasmGC、JS String Builtins 与 JSPI（JavaScript Promise Integration），为 MoonBit `wasm-gc` 生态封装原生的 **PostgreSQL（Wire Protocol v3）** 与 **Redis（RESP2 / RESP3）** 连接库。

目前项目已完成底层基线验证：打通 `wasm-gc` 零拷贝字符串、JSPI 同步风格异步 `fetch` 与出站 TCP 读写，经 `moon-wasm-opt` 优化后核心 `.wasm` 产物仅 **4.0 KB**（Brotli 压缩后 **1.8 KB**），本地 12 项自动化测试全部通过，线上基线运行于 <https://mooncf-app.5kk.workers.dev>。

## 3. 项目方向与通用性说明

- **项目方向**：工具库 / 数据处理（基础软件协议连接库）。
- **通用性说明**：采用「纯 MoonBit 协议编解码层 + 平台无关字节流 `Transport` 抽象 + Cloudflare `connect()` JSPI 适配层」三层解耦架构。协议层不绑定特定运行时，在 Workers 上通过 JSPI 驱动 `cloudflare:sockets`，替换底层传输即可复用至 Native / WASI 等环境；对外提供同步直觉的强类型 API，免除 Asyncify 体积膨胀与沉重 Node 兼容层，兼容自建 PostgreSQL、Cloudflare Hyperdrive、Neon 及 Redis / Valkey。

## 4. 预期使用场景

1. **全球边缘鉴权与高频限流（Redis）**：在 Worker 入口经 `mooncf/redis` 通过 TLS 直连 Redis / Valkey，借助 Pipeline 一次网络往返完成 Session 校验、令牌桶限流（`INCR` / `EXPIRE`）与黑名单拦截。
2. **边缘低延迟数据读写与 BFF 查询（PostgreSQL）**：通过 `mooncf/pg` 连接 Cloudflare Hyperdrive 或云端 PostgreSQL（支持 `SSLRequest` + `socket.startTls()` 动态升级与 SCRAM-SHA-256 认证），以参数化查询和强类型解码完成业务读写与事务。
3. **Cache-Aside 混合数据网关（PG + Redis 协同）**：在同一 MoonBit `wasm-gc` 模块内用同步风格串联「查 Redis → 命中直返 / 未命中查 PG → 回写缓存 TTL」，消除多层异步回调，兼顾极小包体与毫秒级冷启动。
4. **边缘自定义 TCP 协议基座与脚手架**：复用 `mooncf/socket` 字节流桥接、JS String Builtins 配置与 `moon-wasm-opt` 瘦身管线，快速扩展 MySQL、MQTT、SMTP 等边缘原生 TCP 协议库。

## 5. 拟实现的核心功能

- **`mooncf/socket` 传输层（基于已有 4.0 KB 基线升级）**：从单次文本问答升级为长连接二进制字节流（`Bytes` / `Uint8Array`）读写桥接，支持 `secureTransport: "off" | "on" | "starttls"`、`socket.startTls()` 动态 TLS 升级、超时控制与结构化错误映射。
- **`mooncf/pg` PostgreSQL 驱动**：纯 MoonBit 实现 Wire Protocol v3，包含 `SSLRequest` 协商、`StartupMessage`、Cleartext / MD5 / SCRAM-SHA-256 认证、`Simple Query` 与 `Extended Query`（`Parse` / `Bind` / `Execute` / `Sync` 参数化防注入）、事务（`BEGIN` / `COMMIT` / `ROLLBACK`）、常用 OID 类型解码与 `ErrorResponse` 诊断。
- **`mooncf/redis` Redis 驱动**：纯 MoonBit 实现 RESP2 / RESP3 增量流式解析器（处理 TCP 拆包与粘包）、`AUTH` / `HELLO` 认证、KV / Hash / List / ZSet 强类型命令、Pipeline 流水线与 `MULTI` / `EXEC` 事务。
- **测试与生态交付**：纯 MoonBit 协议编解码单元测试、`workerd` + 本地 Docker PostgreSQL / Redis 端到端集成测试、包体与延迟基准测试及 `mooncakes.io` 包结构文档。

## 6. 是否为原创项目、移植项目或参考已有开源项目

**原创项目**（MoonBit 协议编解码器、传输抽象、JSPI / `connect()` 桥接实现及自动化测试部署脚手架均为原创设计与实现）。

## 7. 移植与开源参考说明

本项目为**原创项目，非移植项目**。协议实现严格依据 PostgreSQL Frontend/Backend Protocol v3、Redis RESP2/RESP3 官方公开规范及 W3C WebAssembly 标准（WasmGC、JS String Builtins、JSPI）；运行时依赖 `cloudflare/workerd`（Apache-2.0 协议，<https://github.com/cloudflare/workerd>）与 MoonBit 官方工具链。

## 8. GitHub 仓库链接与提交计划

- **GitHub 仓库**：<https://github.com/net3-run/mooncf>（当前仓库已公开，含可运行基线与完整文档；将补充 OSI 开源许可证，并按 `mooncf/socket` → `mooncf/redis` → `mooncf/pg` → 端到端集成测试分阶段完成不少于 10 个有效 commits）
