# 24 优化项目描述与文档目录

目标：让仓库、README、模块文档与目录结构准确描述拆分后的多模块工程。

- [x] 重写 README 简介、目录结构、包表、安装与依赖方式（`cfpg`/`cfvk`/`cfcore` 分别依赖）。
- [x] 补充 `cfcore/README.md`、`cfpg/README.md`、`cfvk/README.md`。
- [x] 重写 `doc/architecture.md`，更新 `tool/README.md`、`moon.mod` 描述、`package.json` 描述与关键字。
- [x] 同步 `i18n/zh/README.md`、`i18n/en/README.md`，清理 `src/pg`、`src/valkey`、`src/socket`、`src/rt`、RESP2 等旧描述。
- [x] 文档反映最新实测：wasm 136.8 KB / Brotli 48.4 KB，46 项单测与 19 项检查。

验收：文档中的路径与命令全部可执行，目录描述与仓库一致。
