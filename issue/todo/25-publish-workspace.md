# 25 发布 cfcore / cfpg / cfvk 与 mooncf 0.2.0

目标：将拆分后的独立模块发布到 mooncakes，并更新演示 Worker。

- 依次 `moon publish` 发布 `3tieto/cfcore`、`3tieto/cfpg`、`3tieto/cfvk`。
- 根模块 `3tieto/mooncf` 升级到 `0.2.0` 并发布，验证 `moon add` 可解析各模块。
- `./dist.js` 重新部署演示 Worker 并完成线上校验。
- 打 tag `v0.2.0`，更新 README 的版本与包页面链接。

验收：四个 mooncakes 页面可访问，线上演示路由可用，tag 与提交对应。
