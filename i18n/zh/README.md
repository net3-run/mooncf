# mooncf

面向 Cloudflare Workers / `workerd` 的 MoonBit `wasm-gc` 工具集与版本探测 Worker。仓库按 MoonBit 工作区组织为四个可独立复用的模块：

- `cfcore`（`3tieto/cfcore`）：公共底层模块，提供 `rt` 最小异步运行时、`socket`（`cloudflare:sockets` 二进制传输与 JSPI 桥）、`codec`（base64/hex）、`crypto`（SHA-256/HMAC/PBKDF2/随机数/MD5 与 WebCrypto 桥）。
- `cfpg`（`3tieto/cfpg`）：PostgreSQL Wire Protocol v3 客户端，支持 Cleartext/MD5/SCRAM-SHA-256、参数化 Extended Query、事务与 OID 类型解码。
- `cfvk`（`3tieto/cfvk`）：Valkey / Redis 客户端，仅支持 RESP3，包含增量解码器、KV/集合命令、Pipeline 与 `MULTI`/`EXEC`。
- `mooncf`（`3tieto/mooncf`）：版本探测 Worker，首页 `/` 并发检查 PostgreSQL 与 Valkey 连接并返回版本信息。

Worker 的 wasm 仅导出 `pg_version` 与 `valkey_version` 两个函数。经 `moon-wasm-opt` 优化后体积约 89 KB（Brotli 约 36.5 KB）。

## 快速开始

```sh
bun install
cp -r conf.example conf   # 或执行 ./init.sh 拉取私有 conf 仓库
./test.js
./dev.js                  # 本地 workerd，监听 127.0.0.1:8787
curl http://127.0.0.1:8787/
```

`/` 返回运行时信息、PostgreSQL 与 Valkey 的版本探测结果、耗时及错误状态。`conf/dev` 中的连接信息会由 `./dev.js` 生成到 `workerd.dev.capnp`。

## 目录结构

- `moon.work`、`moon.mod`：MoonBit 工作区清单
- `cfcore/`：`rt`、`socket`、`codec`、`crypto` 公共底层模块
- `cfpg/`：PostgreSQL 客户端模块
- `cfvk/`：Valkey RESP3 客户端模块
- `src/`：Worker `foreign_library` 根包
  - `src/app.mbt`：两个 wasm 导出 `pg_version`、`valkey_version`
  - `src/demo/`：`pg_demo.mbt`、`valkey_demo.mbt` 连接探测实现
  - `src/worker/`：`index.js` 路由、`wasm.js` JSPI 包装、`socket.js`、`crypto.js`、`bytes.js`
- `conf/`、`conf.example/`：私有配置与示例配置
- `tool/`：`gen_valkey.mjs`、`gen_pg_types.mjs` 生成脚本
- `test/`：JS 字节桥单元测试
- `lib/`、`build.js`、`dev.js`、`dist.js`、`test.js`：构建、本地运行、部署与测试脚本
- `skill/`：JS、MoonBit 与文档编写规范

## 配置

配置文件位于 `conf/`（已被 git 忽略）或 `conf.example/`，结构为 `cf/`（线上）与 `dev/`（本地）。每个文件使用单个合并的 `export const` 声明扁平字符串环境变量：

```js
// conf/cf/PG.js
export const PG_HOST = 'example.neon.tech',
  PG_PORT = '5432',
  PG_DB = 'neondb',
  PG_USER = 'neondb_owner',
  PG_PASS = 'replace-with-password',
  PG_TLS = 'direct'; // off | on | direct | starttls
```

`CF.js` 导出 `CF_NAME`；`VALKEY.js` 导出 `VALKEY_HOST/PORT/USER/PASS/TLS`。`*_TLS` 仅接受 `off`、`on`、`direct`、`starttls`，非法值会直接报错。

- `./init.sh`：克隆或更新私有 `conf` 仓库。
- `./dev.js`：读取 `conf/dev`，生成 `workerd.dev.capnp` 并启动本地 `workerd`。
- `./dist.js`：构建 wasm、上传 `index.js` 及 Worker 模块与 wasm、写入环境变量绑定、开启 workers.dev 并执行线上首页校验。

## 构建与测试

```sh
./build.js                        # 构建并优化 mooncf.wasm，输出体积
./test.js                         # 完整本地检查
moon build --target wasm-gc --release
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc
bun tool/gen_valkey.mjs --check
bun tool/gen_pg_types.mjs --check
```

`./test.js` 包含：release 构建与 wasm-opt 体积校验、`wasm:js-string` 静态导入检查、`moon check --deny-warn`、MoonBit 单元测试、字节桥测试、两个生成文件的漂移检查，以及 `workerd` 首页与 404 路由测试。

## Worker 实现要点

- `src/worker/wasm.js` 用 `WebAssembly.promising` / `WebAssembly.Suspending` 包装 wasm 与宿主导入；宿主导入仅包含 `env.socket_*` 与 `env.crypto_*`。
- `src/worker/socket.js` 封装 `cloudflare:sockets` 的 `connect()`、`startTls()`、读写、超时与错误状态。
- `src/worker/crypto.js` 提供 WebCrypto 的 SHA-256、HMAC、PBKDF2、随机数与 SASLprep 归一化。
- `src/worker/bytes.js` 在 `Uint8Array` 与单字节 JS 字符串之间做分块转换。
- `src/demo/` 在 wasm 导出边界捕获 `PgClientError` 与 `ValkeyError` 并转换为 `PG_*` / `VALKEY_ERROR:` 错误字符串，避免异常逸出宿主。

## 客户端库

客户端库的详细 API 与示例见各自文档：

- `cfcore/README.md`：`socket`、`codec`、`crypto`、`rt`
- `cfpg/README.md`：PostgreSQL 连接、查询、事务与错误类型
- `cfvk/README.md`：Valkey RESP3 连接、命令封装、Pipeline 与事务

## 代码规范

`skill/` 下维护 JS、MoonBit 与文档规范，核心约定包括：不保留向下兼容分支与废弃别名，避免防御式编程和无意义的 `?.` / `??`，参数判型使用构造器比较，垃圾测试与旧路由测试随功能一起删除。

## 许可证

MIT，见仓库根目录 `LICENSE`。
