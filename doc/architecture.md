# mooncf 架构与目录规划

本工程是面向 Cloudflare Workers / `workerd` 的 MoonBit `wasm-gc` 工作区。原则：**协议实现与 Cloudflare 宿主解耦、公共底层独立复用、JS 侧只做薄胶水、生成代码统一由 `tool/` 产生**。

## 一、工作区与目录结构

```text
mooncf/
├── moon.work                     # MoonBit 工作区：根模块 + cfcore + cfpg + cfvk
├── moon.mod                      # 根模块 3tieto/mooncf（演示 Worker 与基线示例）
├── cfcore/                       # 公共底层模块 3tieto/cfcore
│   ├── moon.mod
│   ├── rt/                       # 最小异步运行时
│   ├── socket/                   # Transport trait + cloudflare:sockets 绑定 + latin1 字节桥
│   ├── codec/                    # base64 / hex 与 CodecError
│   └── crypto/                   # SHA-256/HMAC/PBKDF2/random/SASLprep 与 MD5
├── cfpg/                         # PostgreSQL 客户端模块 3tieto/cfpg（根包 @cfpg）
│   ├── moon.mod
│   ├── moon.pkg
│   ├── wire.mbt / encode.mbt / decode.mbt / auth.mbt / client.mbt
│   └── type_generated.mbt        # tool/gen_pg_types.mjs 生成
├── cfvk/                         # Valkey RESP3 客户端模块 3tieto/cfvk（根包 @cfvk）
│   ├── moon.mod
│   ├── moon.pkg
│   ├── resp.mbt / encode.mbt / decode.mbt / client.mbt
│   ├── cmd.mbt / collections.mbt / pipeline.mbt
│   └── cmd_generated.mbt         # tool/gen_valkey.mjs 生成
├── src/                          # 根模块：Worker foreign_library、演示与基线示例
│   ├── moon.pkg / app.mbt
│   ├── text/ / fetch/ / tcp/
│   ├── demo/                     # pg_demo / valkey_demo / cache_demo
│   └── worker/                   # JS 宿主胶水（index/wasm/socket/crypto/bytes/tcp/upstream）
├── conf/                         # 私有部署配置（gitignore，独立私有仓库 net3/mooncf.conf）
├── conf.example/                 # 配置示例（cf/ 与 dev/，export const 环境变量）
├── init.sh                       # 克隆/更新私有 conf 仓库
├── tool/                         # 代码生成脚本与 JSON 规格
├── test/                         # workerd + 真实 Valkey / PostgreSQL / cache 集成测试
├── lib/                          # Bun 构建、workerd、Cloudflare API 工具
├── issue/{todo,done}/            # 细粒度待办
├── doc/architecture.md
└── i18n/
```

## 二、模块边界

### 1. `3tieto/cfcore`

- `rt`：在 `wasm-gc` 上提供最小协程调度器（`run` / `run_noraise` / `spawn_task` / `Task::wait` / `pause`）。
- `socket`：`Transport` trait 与 `CfTransport`；`TlsMode` 支持 `Off` / `On` / `StartTls`；错误统一为 `SocketError`。协议层只依赖抽象传输。
- `codec`：纯 MoonBit 的 base64/hex 编解码，失败统一抛 `CodecError`。
- `crypto`：宿主 WebCrypto 包装（SHA-256/HMAC/PBKDF2/随机数/SASLprep）与纯 MoonBit MD5；`md5_hex` 复用 `codec.hex_encode`。

### 2. `3tieto/cfpg`

- `wire`：5 字节帧头增量解析、协议常量。
- `encode`：`SSLRequest`、`StartupMessage`、Simple Query、Extended Query（Parse/Bind/Describe/Execute/Sync）。
- `auth`：Cleartext、MD5、SCRAM-SHA-256。
- `decode`：RowDescription/DataRow/Error/Notice/Notification 与 OID 类型映射。
- `client`：`connect`、`query`、`exec`、`query_one`、`query_scalar`、事务与关闭。
- 只依赖 `3tieto/cfcore/socket`、`codec`、`crypto`，不依赖根演示模块。

### 3. `3tieto/cfvk`

- `resp`/`encode`/`decode`：RESP3 值模型、命令编码与增量流式解码（任意拆包/粘包、长度与深度限制）。
- `client`：`connect` 完成 `HELLO 3`（可选 `AUTH`/`SETNAME`/`SELECT`）。
- `cmd`、`collections`、`pipeline`：KV、Hash/List/Set/ZSet/SCAN、Pipeline、`MULTI`/`EXEC`。
- 只依赖 `3tieto/cfcore/socket`；**仅支持 RESP3**。

### 4. 根模块 `3tieto/mooncf`

- `src/` 为 `foreign_library` 根包，导出 Worker 演示函数；`src/demo` 组合 `cfpg` 与 `cfvk` 实现 `/pg`、`/valkey`、`/cache`。
- `src/worker` 是 JS 薄胶水：`socket.js`（`connect()`/`startTls()`/读写/超时）、`crypto.js`（WebCrypto）、`bytes.js`（二进制桥）、`wasm.js`（JSPI 包装并导入 `cfcore` 的 `env.socket_*` 与 `env.crypto_*`）。

## 三、依赖与数据流

```text
mooncf Worker
  ├── src/worker/{index,wasm,socket,crypto,bytes}.js
  └── mooncf.wasm
        ├── src/demo/{pg_demo,valkey_demo,cache_demo}.mbt
        │     ├── cfpg (@cfpg) ──┐
        │     ├── cfvk (@cfvk) ──┼──> cfcore/{socket,rt,codec,crypto}
        │     └── cache_demo ────┘          └── env.socket_* / env.crypto_* [JSPI Suspending]
        └── src/{text,fetch,tcp}/
```

## 四、生成代码

- `tool/gen_valkey.mjs`：`tool/valkey_commands.json` -> `cfvk/cmd_generated.mbt`。
- `tool/gen_pg_types.mjs`：`tool/pg_types.json` -> `cfpg/type_generated.mbt`。
- 生成文件头标注 `GEN BY ... , DON'T EDIT`，脚本支持 `--check`，`./test.js` 校验漂移。

## 四点五、配置与一键部署

- 私有配置在 `conf/`，目录结构与 `conf.example/` 一致：`cf/CF.js`（`CF_NAME`）、`cf/PG.js`（`PG_HOST/PORT/DB/USER/PASS/TLS`）、`cf/VALKEY.js`（`VALKEY_*`）以及 `dev/` 本地配置。每个文件使用 `export const XX = ...` 导出扁平环境变量，不引入字典或协议 DSL。
- `./init.sh` 克隆/更新 `git@atomgit.com:net3/mooncf.conf.git` 到 `conf/`（可用 `MOONCF_CONF_URL` 覆盖）。
- `./dev.js` 读取 `conf/dev` 生成 `workerd.dev.capnp` 环境变量绑定；`./dist.js` 读取 `conf/cf` 上传 Worker 与环境变量（密码字段用 `secret_text`）并运行线上测试（含 `online-pg`/`online-valkey`/`online-cache`）。

## 五、发布形态

- `3tieto/cfcore@0.1.0`：公共底层包（`rt`/`socket`/`codec`/`crypto`）。
- `3tieto/cfpg@0.1.0`：PostgreSQL 客户端。
- `3tieto/cfvk@0.1.0`：Valkey RESP3 客户端。
- `3tieto/mooncf`：演示 Worker 与完整示例；`./dist.js` 发布到 Cloudflare 并线上校验。
- 宿主胶水（`src/worker/*.js`）随仓库提供，使用库时需按 `cfcore/README.md` 的导入表配置。

## 六、迭代规则

1. `issue/todo/NN-*.md` 每个文件是一小步，独立提交，完成后移入 `issue/done/`。
2. 每步要求 `moon check --target wasm-gc`、`moon test --target wasm-gc` 通过；协议相关补单测，宿主相关跑 `./test.js` 与真实服务集成。
3. 生成文件必须可由 `tool/` 脚本复现。
