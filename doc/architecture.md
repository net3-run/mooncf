# mooncf 目录与模块规划

本文件固定第二阶段的模块边界、目录职责与落地顺序。原则是：**协议实现与 Cloudflare 宿主解耦，JS 侧只做薄胶水，MoonBit 侧承担编解码、状态机与人体工学 API，生成代码统一放到 `tool/`**。

## 一、目标目录

```text
mooncf/
├── src/                          # MoonBit 库与 Worker 入口
│   ├── moon.pkg                  # 根包：foreign_library，导出演示函数
│   ├── app.mbt                   # Worker 演示导出入口（hello/analyze/pg/valkey）
│   ├── text/                     # 基线示例：零拷贝字符串
│   ├── fetch/                    # 基线示例：JSPI fetch
│   ├── tcp/                      # 基线示例：单次 TCP 文本交换
│   ├── rt/                       # 最小 MoonBit 异步运行时：run/spawn/join/yield
│   ├── socket/                   # 传输层：Transport 抽象 + Cloudflare connect() 绑定
│   │   ├── moon.pkg
│   │   ├── transport.mbt         # Transport trait、Bytes 读写缓冲、超时与错误
│   │   ├── codec.mbt             # Bytes 与宿主二进制字符串(每字节一个 code unit)互转
│   │   └── cf.mbt                # env.socket_* 宿主导入封装
│   ├── pg/                       # PostgreSQL Wire Protocol v3 客户端
│   │   ├── moon.pkg
│   │   ├── wire.mbt              # 帧解析、长度与协议常量
│   │   ├── encode.mbt            # Startup/SSLRequest/Parse/Bind/Execute/Simple Query
│   │   ├── decode.mbt            # RowDescription/DataRow/ErrorResponse/Notice
│   │   ├── auth.mbt              # Cleartext/MD5/SCRAM-SHA-256
│   │   ├── type.mbt              # OID 与值类型解码、自定义 type map
│   │   └── client.mbt            # connect/query/exec/transaction/close
│   ├── valkey/                   # Valkey / Redis RESP2/3 客户端
│   │   ├── moon.pkg
│   │   ├── resp.mbt              # Resp 值类型与公共错误
│   │   ├── encode.mbt            # 命令数组编码（二进制安全）
│   │   ├── decode.mbt            # 流式增量解析（拆包/粘包）
│   │   ├── client.mbt            # connect/HELLO/AUTH/SELECT/cmd/pipeline/tx
│   │   ├── cmd.mbt               # 手写核心命令（get/set/del/expire/incr/...）
│   │   └── cmd_generated.mbt     # tool/gen_valkey.mjs 生成的命令包装
│   ├── demo/                     # Worker 演示业务，按协议拆分
│   │   ├── moon.pkg
│   │   ├── pg_demo.mbt
│   │   ├── valkey_demo.mbt
│   │   └── cache_demo.mbt        # Redis -> PG -> 回写缓存
│   └── worker/                   # JS 宿主胶水
│       ├── index.js              # 路由分发
│       ├── wasm.js               # JSPI promising/Suspending 包装
│       ├── socket.js             # connect()/startTls()/读写流/超时
│       ├── tcp.js                # 兼容旧 /tcp 示例
│       └── upstream.js
├── tool/                         # 代码生成脚本
│   ├── gen_valkey.mjs            # Valkey 命令定义 -> src/valkey/cmd_generated.mbt
│   ├── gen_pg_types.mjs          # PG OID/错误码表 -> src/pg/type_generated.mbt
│   └── README.md
├── test/                         # 集成测试
│   ├── pg.test.js                # workerd + 本地 PostgreSQL 容器
│   ├── valkey.test.js            # workerd + 本地 Valkey 容器
│   └── cache.test.js             # PG + Valkey 联动
├── lib/                          # Bun 构建、workerd、Cloudflare API 工具
├── issue/
│   ├── todo/                     # 细粒度待办，一项一提交
│   └── done/                     # 完成后移入
├── doc/
│   ├── architecture.md           # 本文件
│   └── mooncf-hackathon2026-proposal.md
├── i18n/                         # 多语言 README
└── build.js / dev.js / test.js / dist.js
```

## 二、模块边界

### 1. `src/rt`：MoonBit 异步运行时

MoonBit `wasm-gc` 没有内置事件循环，但语言层 `async fn` 与 `%async.suspend` 可用。`rt` 提供最小调度器：

- `run(f : async () -> X) -> X`：同步入口，驱动到完成。
- `spawn(f) -> Task[X]`、`Task::join`、`yield`：协程调度。
- 宿主 I/O 仍走 JSPI：MoonBit 侧看起来是同步调用，V8 在 `WebAssembly.Suspending` 边界挂起并恢复整个 Wasm 栈。
- 上层 `pg` 与 `valkey` 的公开 API 统一写成 `async fn`，用户可自然使用 `let conn = @pg.connect(...)` 等写法，并能在同一异步函数内串联 Redis 与 PostgreSQL。

### 2. `src/socket`：二进制传输层

- `Transport` trait 暴露 `write`、`read`、`start_tls`、`close`、`is_closed`，协议层只依赖该抽象。
- Cloudflare 实现 `CfTransport` 调用 `env.socket_*` 宿主导入。
- 二进制桥接采用 JS String Builtins：每个字节映射成一个 UTF-16 code unit 的字符串。MoonBit 侧用 `unsafe_get`/`String::from_array` 零额外编码转换，JS 侧用分块 `String.fromCharCode.apply` 与 `charCodeAt` 写回 `Uint8Array`。
- 宿主能力：`connect({hostname, port}, {secureTransport})`、`socket.opened`、`socket.startTls()`、`writable`/`readable` 读写器、空闲超时与关闭清理。
- 错误统一转成 `SocketError`，不把 JS 异常直接泄漏到协议层。

### 3. `src/valkey`：RESP2/RESP3 客户端

- `encode`：命令数组一次性写入可复用缓冲，字符串按 UTF-8 编码，字节参数二进制安全。
- `decode`：增量状态机，能处理任意拆包、粘包、嵌套数组、Map/Set/Push/Verbatim/BlobError。
- `client`：`connect` 完成 `HELLO 3`（可选 `AUTH`、`SETNAME`、`SELECT`），支持单命令、Pipeline、`MULTI`/`EXEC`、关闭。
- `cmd.mbt`：核心常用命令手写，保证可读性与人体工学。
- `cmd_generated.mbt`：由 `tool/gen_valkey.mjs` 从 Valkey 命令定义生成令牌常量与命令构造器，避免手写大量重复参数校验。

### 4. `src/pg`：PostgreSQL Wire v3 客户端

- `wire`：5 字节帧头解析（支持跨 chunk 拼接）、协议常量。
- `encode`：`SSLRequest`、`StartupMessage`、Simple Query、Extended Query（`Parse`/`Bind`/`Describe`/`Execute`/`Sync`）与事务语句。
- `auth`：Cleartext、MD5、SCRAM-SHA-256。PBKDF2/HMAC/SHA-256 与随机数由宿主 WebCrypto 导入，MoonBit 负责报文、nonce、proof 与服务端签名校验。
- `decode`：`RowDescription`、`DataRow`、`ErrorResponse`、`NoticeResponse`、`NotificationResponse`。按 OID 解码 Bool/Int2/Int4/Int8/Float4/Float8/Text/Bytea/JSON，保留自定义 type map 扩展点。
- `client`：`connect`、`query`（参数化）、`exec`、`transaction`、`close`。

### 5. `src/worker`：JS 薄胶水

- `socket.js`：实现 `connect()` 长连接句柄、`write`/`read`/`startTls`/`close`，所有异步函数用 `WebAssembly.Suspending` 包装。
- `wasm.js`：实例化 wasm，按导出函数决定 `WebAssembly.promising` 包装。
- `index.js`：保留基线路由，新增 `/pg`、`/valkey`、`/cache` 演示路由。

### 6. `tool`：代码生成

- `tool/gen_valkey.mjs`：读取 Valkey 命令 JSON 或内置精简命令表，生成 `cmd_generated.mbt` 与校验摘要；输出文件头标注 `GEN BY tool/gen_valkey.mjs`，支持 `--check` 检测漂移。
- `tool/gen_pg_types.mjs`：生成 OID 与错误字段常量，避免魔术数字散落。
- 生成脚本只依赖 Bun 标准库，可离线运行，生成结果提交入库。

## 三、数据流

```text
Worker JS
  └── src/worker/index.js
        └── wasm.wasm (MoonBit)
              ├── src/demo/valkey_demo.mbt
              │     └── src/valkey (RESP 编解码 + async client)
              │           └── src/socket (Transport trait)
              │                 └── env.socket_*  [JSPI Suspending]
              │                       └── src/worker/socket.js
              │                             └── cloudflare:sockets connect()
              ├── src/demo/pg_demo.mbt
              │     └── src/pg (Wire 编解码 + auth + async client)
              │           └── src/socket
              └── src/demo/cache_demo.mbt
                    └── valkey + pg 顺序组合
```

## 四、发布形态

- MoonBit 侧：以 `mooncf` 模块发布到 mooncakes.io，用户依赖后可 `import { "mooncf/pg" @pg }`、`mooncf/valkey`、`mooncf/socket`、`mooncf/rt`。
- JS 宿主侧：提供 `src/worker/socket.js` 等胶水文件与 `README` 集成说明；演示 Worker 通过 `./dist.js` 发布并验证。
- 版本与文档：README、`i18n/zh/README.md`、`doc/architecture.md` 与示例保持同步。

## 五、迭代规则

1. `issue/todo/NN-*.md` 每个文件是一项可在一次小提交内完成的待办。
2. 每完成一项：实现与测试通过，移动文件到 `issue/done/`，单独 commit。
3. 每项都要求 `moon check --target wasm-gc` 通过，涉及协议的必须有单元测试，涉及宿主的必须有本地 `workerd` 集成测试。
4. 生成文件必须可由 `tool/` 脚本复现，禁止手改生成文件。
