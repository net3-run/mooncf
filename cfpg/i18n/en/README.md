# cfpg

`3tieto/cfpg` is a PostgreSQL Wire Protocol v3 client library targeting Cloudflare Workers (`workerd` + MoonBit `wasm-gc`). It implements binary message codec, authentication handshake, Extended Query parameterized queries, and transaction control directly on top of `3tieto/cfcore/socket` and `3tieto/cfcore/crypto`.

## How It Works

Since the host `socket` and WebCrypto are already encapsulated via V8 JSPI, all `cfpg` interfaces such as `connect`, `query`, and `exec` retain synchronous signatures—introducing no extra `async` closure allocation and not mandating an upper-layer coroutine runtime.

```mermaid
flowchart TD
  A["User code (@cfpg.connect)"] --> B["StartTls? Send SSLRequest and upgrade to TLS"]
  B --> C["StartupMessage + SCRAM-SHA-256 / MD5 / Cleartext"]
  C --> D["errdefer client.close() (auto-release connection on failure)"]
  D --> E["query / exec (Extended Query P/B/D/E/S)"]
  E --> F["FrameDecoder (bitstring zero-copy frame splitting)"]
```

If a network error, TLS rejection, or authentication failure occurs during connection initialization, `connect_with` uses `errdefer` to automatically close the underlying transport handle, preventing socket leaks.

## Installation and Import

Install `3tieto/cfpg`:

```sh
moon add 3tieto/cfpg
```

Import `cfpg` and `cfcore/socket` in `moon.pkg`:

```
import {
  "3tieto/cfpg" @cfpg,
  "3tieto/cfcore/socket" @socket,
}
```

## Quick Example

Connect to a database and execute a query with typed parameters and a transaction:

```moonbit
let client = @cfpg.connect(
  "127.0.0.1",
  port=5432,
  database="demo",
  user=Some("demo"),
  password=Some("secret"),
  tls=@socket.TlsMode::StartTls,
  connect_timeout_ms=5000,
  timeout_ms=5000,
) catch {
  @cfpg.PgServerError(err) => return "PG_SERVER_ERROR: \{err.message} (\{err.code})"
  @cfpg.PgAuthError(msg) => return "PG_AUTH_ERROR: \{msg}"
  @cfpg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: \{msg}"
  @cfpg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: \{msg}"
}
defer client.close()

client.begin()
let result = client.query(
  "SELECT $1::text AS name, $2::int AS n, $3::text AS missing",
  params=[@cfpg.text("Hello"), @cfpg.int(42L), @cfpg.null()],
)
client.commit()
```

On connection close, `client.close()` first sends the full 5-byte Wire v3 Terminate frame to the server, then closes the underlying socket.

## Core Capabilities

- Connection and injection: `connect` is for production connections; `connect_with` accepts a custom `&@socket.Transport`; `PgClient::from_transport` facilitates running queries and codec tests on an already-handshaken channel.
- Authentication protocol: supports trust (no password), Cleartext, MD5 (pure MoonBit implementation), and SCRAM-SHA-256 (based on host WebCrypto and `crypto_normalize`).
- Query and transaction: parameterized queries automatically use Extended Query (Parse / Bind / Describe / Execute / Sync); parameterless queries use Simple Query, preventing SQL injection; provides `begin`, `commit`, `rollback`, and `in_transaction()` state reads.
- Type mapping and errors: `PgParam` supports `null`, `text`, `int`, `float`, `boolean`, `bytes`; results are converted via `PgValue::as_text/as_int/as_float/as_bool/as_bytes`, with `set_type_decoder` to register custom OID decoders; `PgServerError(PgError)` parses SQLSTATE, detail, hint, constraint, table, and column.

## Host Glue and Code Generation

The runtime must ensure the host provides the `env.socket_*` and `env.crypto_*` imports required by `3tieto/cfcore` (see `src/worker/socket.js`, `src/worker/crypto.js`, and `src/worker/wasm.js`).

Common PostgreSQL type OIDs and error field labels are defined in `tool/pg_types.json` and generated into `cfpg/type_generated.mbt` by a script:

```sh
bun tool/gen_pg_types.mjs
bun tool/gen_pg_types.mjs --check
```

## Testing

Run static checks and unit tests at the repository root:

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfpg
```

Unit tests cover message encoding, `FrameDecoder` byte-level fragment handling, `MockPgTransport` query/error capture, and binary `int8` / `float8` and `Terminate` frame regression checks.

## License

MIT, see `LICENSE` at the repository root.
