# cfvk

`3tieto/cfvk` 是面向 Cloudflare Workers（`workerd` + MoonBit `wasm-gc`）的 Valkey / Redis 客户端库，基于 RESP3 协议实现，直接运行在 `3tieto/cfcore/socket` 之上。

## 工作原理

与传统异步包装不同，`cfvk` 的全部命令和 Pipeline 函数都采用同步签名，直接在 V8 JSPI 边界挂起与恢复。底层解码器直接扫描 `BytesView` 寻找 CRLF 分隔符并借助 `@deque.Deque` 缓存多条连续回复，减少中间字符串与字节数组分配。

```mermaid
flowchart TD
  A["@cfvk.connect（发送 HELLO 3）"] --> B["可选 AUTH / SETNAME / SELECT db"]
  B --> C["errdefer client.close()（握手失败关闭）"]
  C --> D["单条命令 / pipeline / transaction 批量写入"]
  D --> E["Decoder（BytesView 零拷贝 + 增量分片）"]
  E --> F["Push 旁路收集，正常回复按序返回"]
```

命令参数和结果载荷均以 `Bytes` 原样传输与存储，避免二进制数据在 UTF-8 解码过程中被损坏。

## 安装与导入

安装 `3tieto/cfvk`：

```sh
moon add 3tieto/cfvk
```

在 `moon.pkg` 中导入 `cfvk` 与 `cfcore/socket`：

```
import {
  "3tieto/cfvk" @cfvk,
  "3tieto/cfcore/socket" @socket,
}
```

## 快速示例

连接 Valkey 并执行键值写入、Pipeline 批量请求与事务：

```moonbit
fn valkey_demo() -> Unit raise @cfvk.ValkeyError {
  let conn = @cfvk.connect(
    "127.0.0.1",
    port=6379,
    password=Some("secret"),
    tls=@socket.TlsMode::Off,
    timeout_ms=3000,
  )
  defer conn.close()

  let _ = @cfvk.set(conn, "user:1", "hello", ex=Some(60L))
  let value = @cfvk.get(conn, "user:1")

  let replies = @cfvk.pipeline(conn, [
    @cfvk.args_incr("counter"),
    @cfvk.args_get("user:1"),
  ])
  let tx = @cfvk.transaction(conn, [
    @cfvk.args_set("tx:a", "1"),
    @cfvk.args_append("tx:a", "2"),
    @cfvk.args_get("tx:a"),
  ])
}
```

示例通过 `raise` 传播 `@cfvk.ValkeyError`，由调用方在应用边界统一处理；跨 JS 的 `#export_name` 导出必须捕获错误并转换为返回值。

若需要在测试中注入内存通道，可调用 `@cfvk.connect_with(transport, ...)` 传入任意实现了 `@socket.Transport` 的对象。

## 支持命令与协议特性

- 握手与连接：`HELLO 3` 自动协商 RESP3，可选 `username`、`password`、`client_name` 与 `database`，握手或 `SELECT` 失败会自动清理连接。
- 增量 RESP3 解码器：覆盖 `+ - : $ _ # , ( ! = * % ~ > |` 全部 RESP3 类型，限制最大行长（64 KB）、单块长度（512 MB）与嵌套深度（128），允许任意拆包和粘包。
- 常用命令集合：
  - String / Key：`ping`、`echo`、`get`、`get_bytes`、`set`、`set_bytes`、`setnx`、`getset`、`del`、`del_one`、`exists`、`expire`、`pexpire`、`ttl`、`pttl`、`incr`、`incr_by`、`decr`、`decr_by`、`mget`、`mget_bytes`、`mset`、`strlen`、`append`。
  - Hash / List / Set / ZSet：`hget`、`hget_bytes`、`hset`、`hset_one`、`hgetall`、`hdel`、`hexists`、`hincrby`、`hlen`、`hkeys`、`hvals`、`lpush`、`rpush`、`lpop`、`rpop`、`lrange`、`llen`、`sadd`、`srem`、`smembers`、`sismember`、`scard`、`zadd`、`zrem`、`zrange`、`zrange_with_scores`、`zscore`、`zcard`、`zincrby`。
  - 扫描与批量：`scan`、`scan_all`、`hscan`、`sscan`、`pipeline`、`pipeline_text`、`multi`、`discard`、`exec`、`transaction`。

## 宿主胶水与代码生成

运行时需提供 `3tieto/cfcore/socket` 所需的 `env.socket_*` 导入（参考 `src/worker/socket.js` 与 `src/worker/wasm.js`）。`cfvk` 不依赖 WebCrypto。

Pipeline 命令构造器 `args_*`（共 51 条命令）定义在 `tool/valkey_commands.json`，由脚本生成到 `cfvk/cmd_generated.mbt`：

```sh
bun tool/gen_valkey.mjs
bun tool/gen_valkey.mjs --check
```

## 测试

在仓库根目录执行静态检查与单元测试：

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfvk
```

单元测试涵盖 RESP3 标量与集合逐字节分片解码、`Int64` 最小值（`-9223372036854775808`）编码，以及基于 `MockValkeyTransport` 的 `HELLO 3` 握手与清理验证。

## 许可证

MIT，见仓库根目录 `LICENSE`。
