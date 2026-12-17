# 24 优化项目描述与文档目录

目标：让仓库、README、模块文档与目录结构准确描述拆分后的多模块工程。

- 重写 README 目录结构、包职责、安装与依赖方式（分别 `moon add 3tieto/cfpg` / `cfvk` / `cfcore`）。
- 补充 `cfcore/README.md`、`cfpg/README.md`、`cfvk/README.md`。
- 更新 `doc/architecture.md`、`tool/README.md`、`package.json` 描述与关键字。
- 同步 `i18n/zh/README.md`、`i18n/en/README.md`，删除对 `src/pg`、`src/valkey`、`src/socket` 的旧描述。
- 重新实测体积与关键路由延迟并写入文档。

验收：文档中的路径与命令全部可执行，目录描述与仓库一致。
