# 20 文档与示例修订

目标：用户照着文档即可接入。

- [x] 修订 `README.md` 与 `i18n/en/README.md`：模块职责、异步模型、JS 胶水、代码生成与集成测试。
- [x] 同步 `i18n/zh/README.md`：中文示例、路由表与本地服务启动命令。
- [x] 增加 PostgreSQL、Valkey（RESP3）、Cache-Aside 演示片段与查询参数说明。
- [x] 写入实测数据：wasm 136.7 KB / Brotli 48.4 KB；本地回环 `/valkey-ping` 约 1.1 ms、`/pg` 约 2.5 ms、`/cache` 命中约 1.0 ms。

验收：文档命令可复制运行；目录与代码一致。
