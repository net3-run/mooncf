# 26 conf 环境变量配置、init.sh 与一键部署线上测试

目标：参考 base0 结构管理私有部署配置，适配 MoonBit Worker 环境变量，并完善一键部署。

- [x] `.gitignore` 忽略 `/conf`、`/conf/`、`workerd.dev.capnp`；新增 `conf.example/{cf,dev}/{CF,PG,VALKEY}.js`。
- [x] 配置采用 `export const` 扁平环境变量格式：`CF_NAME`、`PG_HOST/PORT/DB/USER/PASS/TLS`、`VALKEY_HOST/PORT/USER/PASS/TLS`。
- [x] 创建私有仓库 `git@atomgit.com:net3/mooncf.conf.git` 并推送 `conf/`；`init.sh` 自动克隆/拉取。
- [x] Worker 路由支持从 `env` 读取默认连接参数；Valkey demo/API 支持 AUTH 与 TLS；MoonBit 导出签名同步更新。
- [x] `lib/conf.js` 加载 `export const` 配置并生成 Cloudflare bindings（`*_PASS` 用 `secret_text`）。
- [x] `./dev.js` 将 `conf/dev` 注入生成的 `workerd.dev.capnp`；`./dist.js` 一键构建、上传、绑定环境变量并运行线上测试（含 `online-pg`、`online-valkey`、`online-cache`）。
- [x] 线上实测全部通过：Neon PostgreSQL（TLS + SCRAM）、Redis Cloud（AUTH + RESP3）、Cache-Aside 首次回源与二次命中。

验收：`./init.sh` 可用、`./dist.js` 一键部署成功、线上测试全部 PASS。
