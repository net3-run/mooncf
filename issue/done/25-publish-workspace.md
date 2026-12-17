# 25 发布 cfcore / cfpg / cfvk 与 mooncf 0.2.0

目标：将拆分后的独立模块发布到 mooncakes，并更新演示 Worker。

- [x] `3tieto/cfcore@0.1.0`、`3tieto/cfpg@0.1.0`、`3tieto/cfvk@0.1.0` 已发布到 mooncakes.io，文档页可访问。
- [x] 根模块 `3tieto/mooncf@0.2.0` 已发布（`.moonignore` 排除子模块、conf、node_modules 与文档测试，包体积约 30 KB），`moon add` 可解析。
- [x] `./dist.js` 重新部署 Worker 并完成线上校验：基线 + 真实 Neon PostgreSQL + Redis Cloud + cache-aside 全部 PASS。
- [x] 打 tag `v0.2.0`，README 更新版本与包页面链接。

验收：四个 mooncakes 页面可访问，线上演示路由可用，tag 与提交对应。
