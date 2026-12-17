# 21 发布

目标：完成库与演示的对外发布。

- [x] 增加 MIT `LICENSE`。
- [x] 补全 `moon.mod` 元数据（`3tieto/mooncf`、`0.1.0`、readme/license/repository/description、`preferred_target = "wasm-gc"`），更新内部包导入路径。
- [x] `moon package` 与 `moon publish` 成功发布到 mooncakes.io；`moon publish --dry-run` 通过，包页面 https://mooncakes.io/docs/3tieto/mooncf 可访问，`moon add 3tieto/mooncf` 在临时模块中解析成功。
- [x] npm 评估：库以 MoonBit 源码在 mooncakes 分发，JS 胶水与生成的 `mooncf.wasm`、Cloudflare Worker 打包强绑定，暂不发布 npm 包；`package.json` 保持 `private: true` 仅用于本地脚本与 `workerd` 依赖。
- [x] `./dist.js` 部署演示 Worker 并通过线上校验：https://mooncf-app.5kk.workers.dev（root/hello/fetch/echo 全部通过）。
- [x] README 中英文补充版本、`moon add` 安装方式、包页面、演示地址与 MIT 许可证；打 tag `v0.1.0`。

验收：mooncakes 页面可访问、线上演示路由可用、仓库 tag 与提交对应。
