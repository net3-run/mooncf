# cfvk

`3tieto/cfvk` is a Valkey / Redis client library for Cloudflare Workers (`workerd` + MoonBit `wasm-gc`), implemented over the RESP3 protocol and running directly on top of `3tieto/cfcore/socket`.

## How It Works

Unlike traditional async wrappers, all `cfvk` command and Pipeline functions use synchronous signatures that suspend and resume directly at the V8 JSPI boundary. The underlying decoder scans `BytesView` for CRLF delimiters and uses `@deque.Deque` to buffer multiple consecutive replies, reducing intermediate string and byte-array allocations.

```mermaid
flowchart TD
  A["@cfvk.connect (sends HELLO 3)"] --> B["Optional AUTH / SETNAME / SELECT db"]
  B --> C["errdefer client.close() (close on handshake failure)"]
  C --> D["Single command / pipeline / transaction batch write"]
  D --> E["Decoder (BytesView zero-copy + incremental chunking)"]
  E --> F["Push bypass collection, normal replies returned in order"]
```

Command arguments and result payloads are transmitted and stored as raw `Bytes`, preventing binary data from being corrupted during UTF-8 decoding.

## Installation & Import

Install `3tieto/cfvk`:

```sh
moon add 3tieto/cfvk
```

Import `cfvk` and `cfcore/socket` in `moon.pkg`:

```
import {
  "3tieto/cfvk" @cfvk,
  "3tieto/cfcore/socket" @socket,
}
```

## Quick Example

Connect to Valkey and perform key-value writes, Pipeline batch requests, and transactions:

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

The example propagates `@cfvk.ValkeyError` with `raise`; callers handle it at their application boundary. A `#export_name` export called from JS must catch the error and convert it to a return value.

If you need to inject an in-memory channel for testing, call `@cfvk.connect_with(transport, ...)` with any object that implements `@socket.Transport`.

## Supported Commands & Protocol Features

- Handshake & connection: `HELLO 3` auto-negotiates RESP3, with optional `username`, `password`, `client_name`, and `database`. The connection is automatically cleaned up if the handshake or `SELECT` fails.
- Incremental RESP3 decoder: covers all RESP3 types (`+ - : $ _ # , ( ! = * % ~ > |`), with limits on max line length (64 KB), single chunk size (512 MB), and nesting depth (128). Arbitrary fragmentation and coalescing are supported.
- Common command sets:
  - String / Key: `ping`, `echo`, `get`, `get_bytes`, `set`, `set_bytes`, `setnx`, `getset`, `del`, `del_one`, `exists`, `expire`, `pexpire`, `ttl`, `pttl`, `incr`, `incr_by`, `decr`, `decr_by`, `mget`, `mget_bytes`, `mset`, `strlen`, `append`.
  - Hash / List / Set / ZSet: `hget`, `hget_bytes`, `hset`, `hset_one`, `hgetall`, `hdel`, `hexists`, `hincrby`, `hlen`, `hkeys`, `hvals`, `lpush`, `rpush`, `lpop`, `rpop`, `lrange`, `llen`, `sadd`, `srem`, `smembers`, `sismember`, `scard`, `zadd`, `zrem`, `zrange`, `zrange_with_scores`, `zscore`, `zcard`, `zincrby`.
  - Scan & batch: `scan`, `scan_all`, `hscan`, `sscan`, `pipeline`, `pipeline_text`, `multi`, `discard`, `exec`, `transaction`.

## Host Glue & Code Generation

The runtime must provide the `env.socket_*` imports required by `3tieto/cfcore/socket` (see `src/worker/socket.js` and `src/worker/wasm.js`). `cfvk` does not depend on WebCrypto.

The Pipeline command constructors `args_*` (51 commands total) are defined in `tool/valkey_commands.json` and generated into `cfvk/cmd_generated.mbt` by a script:

```sh
bun tool/gen_valkey.mjs
bun tool/gen_valkey.mjs --check
```

## Testing

Run static checks and unit tests from the repository root:

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfvk
```

Unit tests cover byte-by-byte chunked decoding of RESP3 scalars and collections, `Int64` minimum value (`-9223372036854775808`) encoding, and `HELLO 3` handshake and cleanup verification based on `MockValkeyTransport`.

## License

MIT; see `LICENSE` in the repository root.
