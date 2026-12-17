# mooncf

A MoonBit `wasm-gc` toolkit and version probe Worker for Cloudflare Workers / `workerd`. The repository is a MoonBit workspace with four independently reusable modules:

- `cfcore` (`3tieto/cfcore`): shared low-level module providing the `rt` minimal async runtime, `socket` (`cloudflare:sockets` binary transport with a JSPI bridge), `codec` (base64/hex), and `crypto` (SHA-256/HMAC/PBKDF2/random/MD5 with a WebCrypto bridge).
- `cfpg` (`3tieto/cfpg`): PostgreSQL Wire Protocol v3 client supporting Cleartext/MD5/SCRAM-SHA-256, parameterized Extended Query, transactions, and OID type decoding.
- `cfvk` (`3tieto/cfvk`): Valkey / Redis client with RESP3 support only, including an incremental decoder, KV/collection commands, Pipeline, and `MULTI`/`EXEC`.
- `mooncf` (`3tieto/mooncf`): version probe Worker whose home page `/` checks PostgreSQL and Valkey connectivity concurrently and returns version information.

The Worker wasm exports only `pg_version` and `valkey_version`. After `moon-wasm-opt`, the artifact is about 89 KB (about 36.5 KB with Brotli).

## Quick Start

```sh
bun install
cp -r conf.example conf   # or run ./init.sh to fetch the private conf repository
./test.js
./dev.js                  # local workerd on 127.0.0.1:8787
curl http://127.0.0.1:8787/
```

`/` returns runtime information, PostgreSQL and Valkey probe results, timings, and error status. Connection settings in `conf/dev` are generated into `workerd.dev.capnp` by `./dev.js`.

## Directory Layout

- `moon.work`, `moon.mod`: MoonBit workspace manifests
- `cfcore/`: shared `rt`, `socket`, `codec`, and `crypto` modules
- `cfpg/`: PostgreSQL client module
- `cfvk/`: Valkey RESP3 client module
- `src/`: Worker `foreign_library` root package
  - `src/app.mbt`: the two wasm exports `pg_version` and `valkey_version`
  - `src/demo/`: `pg_demo.mbt` and `valkey_demo.mbt` probe implementations
  - `src/worker/`: `index.js` routing, `wasm.js` JSPI wrappers, `socket.js`, `crypto.js`, `bytes.js`
- `conf/`, `conf.example/`: private and example configurations
- `tool/`: `gen_valkey.mjs` and `gen_pg_types.mjs` generators
- `test/`: JS byte bridge tests
- `lib/`, `build.js`, `dev.js`, `dist.js`, `test.js`: build, local run, deploy, and test scripts
- `skill/`: JavaScript, MoonBit, and documentation guidelines

## Configuration

Configuration lives in `conf/` (gitignored) or `conf.example/`, with `cf/` (production) and `dev/` (local) stages. Every config file uses one merged `export const` declaration with flat string environment variables:

```js
// conf/cf/PG.js
export const PG_HOST = 'example.neon.tech',
  PG_PORT = '5432',
  PG_DB = 'neondb',
  PG_USER = 'neondb_owner',
  PG_PASS = 'replace-with-password',
  PG_TLS = 'direct'; // off | on | direct | starttls
```

`CF.js` exports `CF_NAME`; `VALKEY.js` exports `VALKEY_HOST/PORT/USER/PASS/TLS`. `*_TLS` only accepts `off`, `on`, `direct`, or `starttls`; invalid values fail immediately.

- `./init.sh`: clone or update the private `conf` repository.
- `./dev.js`: read `conf/dev`, generate `workerd.dev.capnp`, and start local `workerd`.
- `./dist.js`: build the wasm, upload `index.js` with Worker modules and wasm, write environment bindings, enable workers.dev, and verify the online home page.

## Build and Test

```sh
./build.js                        # build and optimize mooncf.wasm and print sizes
./test.js                         # complete local checks
moon build --target wasm-gc --release
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc
bun tool/gen_valkey.mjs --check
bun tool/gen_pg_types.mjs --check
```

`./test.js` covers the release build and wasm-opt size check, static `wasm:js-string` import checks, `moon check --deny-warn`, MoonBit unit tests, byte bridge tests, drift checks for both generated files, and `workerd` home page and 404 route tests.

## Worker Implementation

- `src/worker/wasm.js` wraps wasm exports and host imports with `WebAssembly.promising` / `WebAssembly.Suspending`; host imports are limited to `env.socket_*` and `env.crypto_*`.
- `src/worker/socket.js` bridges `cloudflare:sockets` `connect()`, `startTls()`, reads, writes, timeouts, and error state.
- `src/worker/crypto.js` provides WebCrypto SHA-256, HMAC, PBKDF2, random bytes, and SASLprep normalization.
- `src/worker/bytes.js` converts between `Uint8Array` and single-byte JS strings in chunks.
- `src/demo/` catches `PgClientError` and `ValkeyError` at the wasm export boundary and converts them to `PG_*` / `VALKEY_ERROR:` strings so exceptions never escape to the host.

## Client Libraries

See each library document for full APIs and examples:

- `cfcore/README.md`: `socket`, `codec`, `crypto`, `rt`
- `cfpg/README.md`: PostgreSQL connections, queries, transactions, and error types
- `cfvk/README.md`: Valkey RESP3 connections, command wrappers, Pipeline, and transactions

## Code Guidelines

`skill/` contains JavaScript, MoonBit, and documentation guidelines. Key rules: do not keep backward compatibility branches or deprecated aliases, avoid defensive programming and unnecessary `?.` / `??`, compare constructors for parameter type checks, and delete junk tests and old route tests together with removed features.

## License

MIT; see `LICENSE` in the repository root.
