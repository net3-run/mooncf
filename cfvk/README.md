# cfvk

`3tieto/cfvk` 是面向 Cloudflare Workers / `workerd` 的 Valkey / Redis 客户端模块，根包即 `3tieto/cfvk`（导入别名 `@cfvk` 或 `@valkey`），**仅支持 RESP3**。

## 安装

```sh
moon add 3tieto/cfvk
```

```
import {
  "3tieto/cfvk" @cfvk,
  "3tieto/cfcore/socket" @socket,
}
```

## 功能

- 连接：`connect` 完成 `HELLO 3`（可选 `AUTH`/`SETNAME`/`SELECT`），默认 TLS 模式可配。
- 增量 RESP3 解码器：支持 `+ - : $ _ # , ( ! = * % ~ > |`，允许任意拆包/粘包，带长度与嵌套深度限制。
- 命令：`ping`、`get`/`get_bytes`、`set`/`set_bytes`、`setnx`、`del`、`exists`、`expire`/`ttl`、`incr`/`decr`、`mget`/`mset`、`hget`/`hset`/`hgetall`/`hdel`、`lpush`/`rpush`/`lpop`/`rpop`/`lrange`、`sadd`/`srem`/`smembers`/`sismember`、`zadd`/`zrem`/`zrange`/`zrange_with_scores`/`zscore`、`scan`/`scan_all`/`hscan`/`sscan`。
- Pipeline 与事务：`pipeline`、`pipeline_text`、`multi`/`discard`/`exec`、`transaction`；命令构造器 `args_*` 由 `tool/gen_valkey.mjs` 生成到 `cmd_generated.mbt`。

## 示例

```moonbit
let conn = @cfvk.connect(
  "127.0.0.1",
  port=6379,
  password=Some("secret"),
  timeout_ms=3000,
) catch {
  @cfvk.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
}
defer conn.close()
let _ = @cfvk.set(conn, "user:1", "hello", ex=Some(60L))
let value = @cfvk.get(conn, "user:1")
let _ = @cfvk.hset(conn, "user:1:profile", [("name", "moon"), ("lang", "zh")])
let replies = @cfvk.pipeline(conn, [
  @cfvk.args_incr("counter"),
  @cfvk.args_get("user:1"),
])
```

公开 API 为 MoonBit `async fn`，在 Worker 导出中通过 `@rt.run_noraise(() => { ... })` 驱动。

## 宿主胶水依赖

`cfvk` 依赖 `3tieto/cfcore/socket`，需要宿主提供 `env.socket_*` 导入（`cloudflare:sockets`），参考仓库 `src/worker/socket.js` 与 `src/worker/wasm.js`。

## 测试

```sh
moon test --target wasm-gc -C cfvk
```

仓库根目录 `./test.js` 会在本地 Valkey/Redis 可用时运行真实集成测试。

MIT License.
