# mooncf

A MoonBit `wasm-gc` toolkit and demo project for Cloudflare Workers / `workerd`. The repository is organized as a MoonBit workspace, split into independently publishable, on-demand dependency modules:

- **`cfcore`** (`3tieto/cfcore`): Common low-level module — `rt` minimal async runtime, `socket` (`cloudflare:sockets` binary transport and JSPI bridge), `codec` (base64/hex), `crypto` (SHA-256/HMAC/PBKDF2/MD5 and WebCrypto bridge).
- **`cfpg`** (`3tieto/cfpg`): PostgreSQL Wire Protocol v3 client, supporting Cleartext/MD5/SCRAM-SHA-256, parameterized Extended Query, transactions, and OID type decoding.
- **`cfvk`** (`3tieto/cfvk`): Valkey / Redis client, **RESP3 only**, including incremental decoder, KV/collection commands, Pipeline, and `MULTI`/`EXEC`.
- **`mooncf`** (`3tieto/mooncf`): Demo Worker (`/pg`, `/valkey`, `/cache`) and baseline examples (JS String Builtins zero-copy, JSPI async `fetch`, `cloudflare:sockets` TCP).

The full demo wasm is approximately 136.6 KB after `moon-wasm-opt` optimization (Brotli 48.8 KB).

## 1. Background

Cloudflare Workers and its open-source runtime `workerd` run on V8 Isolates, with strict limits on script package size and cold-start latency. Introducing non-JavaScript languages into such an environment has historically been blocked by three main issues:

- **Runtime size**: Languages with GC (e.g., Go) typically must bundle the runtime and GC together into the `.wasm`, often reaching several MB; Rust is smaller but requires managing ownership and `wasm-bindgen` glue in business logic.
- **String encoding/decoding overhead**: Traditional Wasm has no native string type. Every time a string is passed between JS and Wasm, UTF-8/UTF-16 conversion and memory copying must be performed in linear memory.
- **Async I/O adaptation**: Edge logic heavily relies on `fetch` and network connections. Traditional synchronous Wasm cannot directly await a JS `Promise`, while using Asyncify instrumentation increases the output size.

MoonBit and three WebAssembly features simultaneously solve all three issues:

- **WasmGC**: Object layout and garbage collection are handled directly by the host V8 engine, eliminating the need to bundle a runtime into the `.wasm`.
- **JS String Builtins**: Through `wasm:js-string` and `wasm:js/string-constants`, MoonBit `String` directly maps to JS string objects in V8, enabling zero-copy argument passing and return.
- **JSPI (JavaScript Promise Integration)**: Through `WebAssembly.Suspending` and `WebAssembly.promising`, V8 suspends and resumes the Wasm call stack, allowing MoonBit to call host async APIs with ordinary synchronous code.

Earlier `workerd` versions did not pass the compiler options required by JS String Builtins when loading static `.wasm` modules, causing instantiation failure for modules containing `wasm:js-string`. The new `workerd` (verified version in this article: `workerd@1.20261216.1` / V8 `16.0.141.12`) adds the `wasm_esm_integration_builtins` compatibility flag and provides native JSPI, enabling this combination to run fully both locally and in production.

## 2. Objectives

1. Provide a minimal MoonBit `wasm-gc` + `workerd` project template that can be directly decomposed and reused.
2. Verify zero-copy interoperability of `JS String Builtins` with ASCII, Chinese, and emoji surrogate pairs.
3. Verify asynchronous `fetch` and outbound TCP connections via `cloudflare:sockets` through the JSPI bridge.
4. Provide `moon-wasm-opt` size-tuning parameters, local automated tests, and a Cloudflare API deployment script to lay the groundwork for subsequent PostgreSQL / Redis connection library encapsulation.

## 3. Structure and Toolchain

### Call Relationships

```mermaid
flowchart TD
    Client["HTTP Client (curl / browser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP routing"]
        WasmJS["src/worker/wasm.js — JSPI wrapper (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        SocketJS["src/worker/socket.js — cloudflare:sockets"]

        Index -->|"calls exported function"| WasmJS
        WasmJS <-->|"zero-copy String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspend/resume)"| Upstream
        Wasm -.->|"env.socket_* (JSPI suspend/resume)"| SocketJS
    end

    SocketJS -->|"connect() outbound TCP"| TcpSrv["TCP / PG / Valkey services"]
```

`index.js` handles request reception and route dispatching; `wasm.js` instantiates the `.wasm` and bridges async capabilities via JSPI. String processing and result assembly run in `_build/mooncf.wasm`.

### Directory Listing

**Workspace Modules**

- `moon.work`: MoonBit workspace manifest, linking the root application module with independent library modules
- `cfcore/` (`3tieto/cfcore`): Common low-level module
  - `cfcore/rt/`: Minimal async runtime (`run`, `run_noraise`, `spawn_task`, `Task::wait`, `pause`)
  - `cfcore/socket/`: `Transport` trait, `CfTransport`, `TlsMode`, timeouts, and latin1 byte bridge
  - `cfcore/codec/`: `base64_encode`/`base64_decode`, `hex_encode`/`hex_decode`, `CodecError`
  - `cfcore/crypto/`: WebCrypto-backed `sha256` / `hmac_sha256` / `pbkdf2_sha256` / `random_bytes` / `normalize_password` and pure MoonBit `md5_hex`
- `cfpg/` (`3tieto/cfpg`): PostgreSQL Wire Protocol v3 module (root package `@cfpg`)
  - `wire.mbt`, `encode.mbt`, `decode.mbt`, `auth.mbt`, `client.mbt`, `type_generated.mbt`
- `cfvk/` (`3tieto/cfvk`): Valkey RESP3 module (root package `@cfvk`)
  - `resp.mbt`, `encode.mbt`, `decode.mbt`, `client.mbt`, `cmd.mbt`, `collections.mbt`, `pipeline.mbt`, `cmd_generated.mbt`
- `src/` (root module `3tieto/mooncf`): Worker `foreign_library` package, demo business logic, and baseline examples
  - `src/app.mbt`: Worker exported functions
  - `src/text/`, `src/fetch/`, `src/tcp/`: Baseline examples
  - `src/demo/`: `pg_demo.mbt`, `valkey_demo.mbt`, `cache_demo.mbt`

**Worker host glue (`src/worker/`)**

- `src/worker/index.js`: `workerd` entry point and HTTP routing
- `src/worker/wasm.js`: Instantiates wasm and wraps host `env.*` imports with JSPI
- `src/worker/socket.js`: `cloudflare:sockets` `connect()` / `startTls()` / read-write / timeout bridge
- `src/worker/crypto.js`: WebCrypto SHA-256 / HMAC / PBKDF2 / random / SASLprep bridge
- `src/worker/bytes.js`: Binary string ↔ `Uint8Array` conversion
- `src/worker/upstream.js`: Upstream fetch latency demo

**Configuration & Scripts**

- `moon.mod`, `moon.work`, `cfcore/moon.mod`, `cfpg/moon.mod`, `cfvk/moon.mod`: Module and workspace manifests
- `tool/gen_valkey.mjs` -> `cfvk/cmd_generated.mbt`; `tool/gen_pg_types.mjs` -> `cfpg/type_generated.mbt`
- `workerd.capnp`, `build.js` / `lib/build.js`, `test.js` / `lib/*`, `dev.js`, `dist.js`
- `test/`: Integration tests with workerd and real Valkey / PostgreSQL / cache

### Toolchain Versions

| Tool | Version |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Step-by-Step Walkthrough

### Step 1: Get It Running

After installing dependencies, run `./test.js` to confirm that MoonBit, Bun, and `workerd` on your machine all work together correctly:

```sh
bun install
./test.js
```

Once the tests pass, the output looks like this:

```text
PASSED moon-build-release-wasm-opt: 6.2 KB -> 4.0 KB (saved 2.2 KB, 35.9%), br=1.8 KB
PASSED wasm-js-string-builtins-imports
PASSED workerd-start
PASSED http-root
PASSED http-hello-unicode-string
PASSED http-echo-post-body
PASSED string-analyze-builtins
PASSED string-analyze-empty
PASSED async-fetch-jspi
PASSED tcp-connect-local
PASSED http-not-found
PASSED http-method-not-allowed

SUMMARY passed=12 failed=0 skipped=0
```

To manually hit individual routes, run `./dev.js` to start the local service. It listens on both `127.0.0.1:8787` (HTTP) and `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

You can then verify the endpoints with `curl`:

```sh
# Runtime, exported functions, and JSPI support status
curl http://127.0.0.1:8787/

# Pass a Chinese argument and get back a greeting string
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# String analysis mixing ASCII, Chinese, and Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST multiline text round-trip
curl -X POST --data-binary 'line1
Hello 👋' http://127.0.0.1:8787/echo

# Async request to the upstream delay endpoint via JSPI
curl 'http://127.0.0.1:8787/fetch'

# Request the local TCP echo service on port 19999 via JSPI and connect()
curl 'http://127.0.0.1:8787/tcp'

# Send a raw HTTP/1.0 request to example.com:80 over TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

The repository code is also deployed at <https://mooncf-app.5kk.workers.dev/> — simply replace `http://127.0.0.1:8787` in the commands above with the live URL to access it directly (see Step 4 for TCP limitations in production).

### Step 2: Zero-Copy Strings (JS String Builtins)

Without JS String Builtins, string exchanges between JS and Wasm require encoding conversion and copying through linear memory. With this feature enabled, MoonBit's `String` maps directly to V8's native JS string references, so function arguments, return values, and string concatenation no longer copy through linear memory.

The root package configuration file `src/moon.pkg` is as follows:

```moonbit
pkgtype(kind: "foreign_library")

import {
  "mooncf/src/text" @text,
  "mooncf/src/fetch" @fetch,
  "mooncf/src/tcp" @tcp,
}

options(
  link: {
    "wasm-gc": {
      "use-js-builtin-string": true,
      "imported-string-constants": "wasm:js/string-constants",
    },
  },
)
```

`foreign_library` indicates the root package is compiled as a library module for the host to call. The sub-packages `src/text/moon.pkg`, `src/fetch/moon.pkg`, and `src/tcp/moon.pkg` are declared as `pkgtype(kind: "library")` and share the same `wasm-gc` linking options.

`src/app.mbt` uses `#export_name(...)` to export entry functions, and `src/text/text.mbt` uses standard string methods directly:

```moonbit
///|
pub fn hello(name : String) -> String {
  "Hello, " + name + "! 👋"
}

///|
pub fn analyze(text : String) -> String {
  let code_units = text.length()
  let code_points = text.char_length()
  let first = match text.get_char(0) {
    Some(c) => c.to_string()
    None => "<empty>"
  }
  let prefix = text.clamped_view(start=0, end=3).to_owned()
  let reversed = text.rev()
  "code_units=" +
  code_units.to_string() +
  "|code_points=" +
  code_points.to_string() +
  "|first=" +
  first +
  "|prefix=" +
  prefix +
  "|reversed=" +
  reversed
}
```

When `"Hello 世界 👋"` is passed in, `/analyze` returns `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. The emoji `👋` occupies 2 UTF-16 code units, so `length()` is `11`; `char_length()`, which counts Unicode code points, is `10`; and `rev()` does not break surrogate pairs.

On the host side, the compatibility flag must be enabled in `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Without this flag, `workerd` treats `wasm:js-string` as a regular import lookup, causing instantiation to fail.

Parsing `_build/mooncf.wasm` with `lib/wasm.js` reveals all static imports:

```text
env.fetch
env.socket_* (socket_connect, socket_write, socket_read, socket_start_tls, socket_close, socket_set_timeout, socket_error)
env.crypto_* (crypto_random, crypto_sha256, crypto_hmac_sha256, crypto_pbkdf2_sha256, crypto_normalize)
wasm:js-string: length, charCodeAt, equals, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: string constants global
```

When `GET /` is accessed at runtime in `workerd`, `WebAssembly.Module.imports()` returns only `env`, because the builtins and string constants are already provided directly by the embedder.

### Step 3: Asynchronous `fetch` (JSPI)

`moonbitlang/core/async` currently has no `wasm-gc` event-loop implementation; calling `@async.sleep` directly throws `sleep() is unimplemented on WASM backend`. This project uses JSPI to hook into async I/O: the MoonBit side keeps synchronous function signatures, and V8 suspends and resumes the Wasm call stack during waits.

First, declare the host import function `env.fetch` in `src/fetch/fetch.mbt` according to the synchronous signature:

```moonbit
///|
fn host_fetch(path : String) -> String = "env" "fetch"

///|
pub fn summarize(path : String) -> String {
  let body = host_fetch(path)
  let size = body.length()
  let preview = body.clamped_view(start=0, end=32).to_owned()
  "moonbit-fetched(" + preview + ") size=" + size.to_string()
}
```

Next, set up the JSPI wrapping on both sides in `src/worker/wasm.js`: wrap async imports with `WebAssembly.Suspending`, and export the async entry point with `WebAssembly.promising` as a function returning a `Promise`:

```js
const suspending = (fn) => new WebAssembly.Suspending(fn),
  promising = (fn) => WebAssembly.promising(fn);

const initExports = (env) => {
  const imports = {
      env: {
        fetch: suspending(async (path) => {
          const response = await env.UPSTREAM.fetch(new Request("http://upstream" + path));
          return await response.text();
        }),
        socket_connect: suspending(socketConnect),
        socket_write: suspending(socketWrite),
        socket_read: suspending(socketRead),
        socket_start_tls: suspending(socketStartTls),
        socket_close: socketClose,
        socket_set_timeout: socketSetTimeout,
        socket_error: socketError,
        crypto_random: cryptoRandom,
        crypto_sha256: suspending(cryptoSha256),
        crypto_hmac_sha256: suspending(cryptoHmacSha256),
        crypto_pbkdf2_sha256: suspending(cryptoPbkdf2Sha256),
        crypto_normalize: cryptoNormalize,
      },
    },
    instance = new WebAssembly.Instance(WASM_MODULE, imports),
    wasm_exports = instance.exports;
  return {
    hello: wasm_exports.hello,
    analyze: wasm_exports.analyze,
    fetchSummary: promising(wasm_exports.fetch_summary),
    tcpExchange: promising(wasm_exports.tcp_exchange),
  };
};
```

To verify the suspension and resumption process, `src/worker/upstream.js` uses `await scheduler.wait(ms)` to create a real async delay:

```js
const STATUS_NOT_FOUND = 404,
  DEFAULT_DELAY_MS = 200,
  DEFAULT_TEXT = "upstream ok";

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname !== "/delay") {
      return Response.json({ error: "not_found" }, { status: STATUS_NOT_FOUND });
    }
    const ms = Number(url.searchParams.get("ms") ?? DEFAULT_DELAY_MS),
      body = url.searchParams.get("text") ?? DEFAULT_TEXT;
    await scheduler.wait(ms);
    return new Response(body, {
      headers: { "content-type": "text/plain; charset=utf-8" },
    });
  },
};
```

When requesting `/fetch?path=/delay?ms=300&text=...`, V8 enters Wasm via `fetchSummary` and calls `host_fetch`; hitting the `Suspending` import, it suspends the current stack frame. Once `upstream.js` responds, V8 resumes the stack frame, continues executing `summarize`, and ultimately fulfills the `Promise`.

### Step 4: Native TCP (`cloudflare:sockets`)

Outbound TCP reuses the same JSPI mechanism. `src/tcp/tcp.mbt` establishes connections through the shared `socket` module and reads/writes UTF-8 byte streams, then truncates the result to the first 64 characters and returns it as a summary:

```moonbit
///|
pub fn exchange(host : String, port : Int32, request : String) -> String {
  let transport = @socket.connect(host, port) catch {
    @socket.SocketError(msg) => return "TCP_ERROR: " + msg
  }
  defer transport.close()
  ...
}
```

`src/worker/socket.js` calls Cloudflare Workers' `connect()` to establish a long-lived connection (supporting `"off"` / `"on"` / `"starttls"` and upgrades via `socket.startTls()`), serializes reads and writes, and records error information:

```js
import { connect } from "cloudflare:sockets";
import { bytesToChars, charsToBytes } from "./bytes.js";

const TLS_OFF = 0,
  TLS_MODE_LI = ["off", "on", "starttls"];

export const socketConnect = async (host, port, mode, timeout_ms) => {
    const handle = { host, port, mode, timeout_ms: Number(timeout_ms) || 0, error: "", closed: false },
      secure_transport = TLS_MODE_LI[mode] ?? TLS_MODE_LI[TLS_OFF];
    try {
      handle.socket = connect({ hostname: host, port }, { secureTransport: secure_transport });
      await withTimeout(handle.socket.opened, handle.timeout_ms, "connect");
    } catch (error) {
      return failError(handle, error);
    }
    return handle;
  },
  socketStartTls = async (handle) => {
    if (handle.closed) return failCode(handle, new Error("socket closed"));
    try {
      resetStreams(handle);
      handle.socket = handle.socket.startTls();
      await withTimeout(handle.socket.opened, handle.timeout_ms, "startTls");
      handle.error = "";
      return OK;
    } catch (error) {
      return failCode(handle, error);
    }
  };
```

All connection errors are written to `handle.error`. On the MoonBit side, when a read or write fails or returns `-1` / `""`, the error message is retrieved via `socket_error` and converted into a `SocketError`.

Local execution requires allowing `workerd` to access the local loopback and network. The `workerd.capnp` config defines the `internet` service:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

The accompanying `lib/tcp-server.js` listens on `127.0.0.1:19999`, writes back `"echo:" + payload` upon receiving data, and closes the connection. All `/tcp` tests pass under a standalone local `workerd` instance; however, the current test account's `connect()` call on Cloudflare's live platform returns `TCP_ERROR: proxy request failed`, so `./dist.js` skips live TCP validation by default. Force it to run with `CF_TEST_TCP=1 ./dist.js`.

### Step 5: Size Optimization (`moon-wasm-opt`)

`lib/build.js` invokes `moon-wasm-opt` (Binaryen 125), bundled with the MoonBit toolchain, for a secondary optimization pass after the `release` build:

| Stage | Size |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| `release` + `moon-wasm-opt` | `4.0 KB` (reduced by 2.2 KB, a 35.9% decrease) |
| After Brotli compression | `1.8 KB` |

The command used is as follows:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

The parameters fall into three groups:

- `--enable-gc --enable-reference-types --enable-multivalue`: enables WasmGC, reference types, and multi-value return support.
- `-O4 --converge`: applies the highest optimization level and iterates until the output size stabilizes.
- `--strip-debug --strip-producers --strip-target-features`: removes debug information and non-runtime metadata sections.

Two categories of passes must not be enabled: `--gto` / `--remove-unused-types` / `--type-merging` require the `--closed-world` assumption and would break library modules that carry host `imports`; `--minify-imports` renames import symbols and would break the module and built-in binding conventions used by `workerd`.

### Step 6: Routing, Testing, and Deployment

#### HTTP Routing


#### Automated Testing and Deployment

`./test.js` performs the build and size verification, `wasm:js-string` static checks, 46 MoonBit unit tests, byte-bridge tests, drift checks for the two generated files, the homepage `workerd` test, and legacy-route cleanup checks (10 checks in total at present). `./dist.js` handles production deployment and verifies the homepage against real PostgreSQL and Valkey instances.

Live deployment is handled by `./dist.js` and `lib/cloudflare.js` calling the Cloudflare Workers REST API v4 directly, with no need to install `wrangler`. Before deploying, export `CF_ID` and `CF_TOKEN` in `~/.config/token/cf.js` (or specify a path via `CF_CONFIG`):

### Deployment Configuration (`conf/`, `./init.sh`, `./dist.js`)

- Private configuration is kept in `conf/` (already ignored by `.gitignore`) and stored in the private repository `git@atomgit.com:net3/mooncf.conf.git`.
- `./init.sh` clones `<origin>.conf.git` (overridable via `MOONCF_CONF_URL`) into `conf/` on first run, and subsequently runs pull to update it.
- `conf/` has the same structure as `conf.example/` and is divided into `cf/` (production) and `dev/` (local). Configuration files use flat environment variables and the `export const` format:

```js
// conf/cf/PG.js
export const PG_HOST = 'example.neon.tech'
export const PG_PORT = '5432'
export const PG_DB = 'neondb'
export const PG_USER = 'neondb_owner'
export const PG_PASS = 'replace-with-password'
export const PG_TLS = 'direct' // off | starttls | on/direct
```

- `CF.js` exports `CF_NAME = 'mooncf-app'`; `VALKEY.js` exports `VALKEY_HOST/PORT/USER/PASS/TLS`. `conf.example/` provides placeholder files with the same names.
- `./dev.js` reads `conf/dev`, injects the generated `workerd.dev.capnp` environment variables, and then starts the local `workerd`.
- `./dist.js` is a one-command deployment script: it builds the wasm, reads `conf/cf`, uploads `mooncf-app` and `mooncf-upstream` and writes environment variable bindings (`*_PASS` uses `secret_text`), enables workers.dev, and runs the online tests; when `PG_HOST`/`VALKEY_HOST` are configured, it also runs `online-pg`, `online-valkey`, and `online-cache` (data tests can be skipped with `CF_TEST_DATA=0`).

```js
export const CF_ID = "Cloudflare Account ID",
  CF_TOKEN = "API Token with permission to edit Workers";
```

After running `./dist.js`, the script recompiles and optimizes the `.wasm`, uploads `mooncf-upstream` and `mooncf-app` and binds them to `UPSTREAM`, enables their `workers.dev` subdomains, and then runs `onlineCases` validation against the live addresses.

#### Common Commands

| Command | Description |
| --- | --- |
| `bun install` | Install dependencies (including `workerd`) |
| `./build.js` | Build, optimize, and output the `.wasm` and Brotli sizes |
| `./test.js` | Run build, static imports, and local integration tests |
| `./dev.js` | Start a local `workerd` instance (`127.0.0.1:8787`) and a TCP echo service (`127.0.0.1:19999`) |
| `./dist.js` | Deploy to Cloudflare and run online validation |
| `CF_TEST_TCP=1 ./dist.js` | Deploy and force the online TCP validation to run |

## 5. PostgreSQL and Valkey Client Libraries

### Package Structure and Dependency Model

The workspace is split by functionality, with each module published separately to mooncakes (independent module version `0.1.0`):

```sh
moon add 3tieto/cfpg   # PostgreSQL client
moon add 3tieto/cfvk   # Valkey RESP3 client
moon add 3tieto/cfcore # Shared low-level foundation (also automatically depended on by the two modules above)
```

Import them as needed in `moon.pkg`:

```
import {
  "3tieto/cfpg" @pg,
  "3tieto/cfvk" @valkey,
  "3tieto/cfcore/rt" @rt,
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
}
```

- `cfpg`: https://mooncakes.io/docs/3tieto/cfpg
- `cfvk`: https://mooncakes.io/docs/3tieto/cfvk
- `cfcore`: https://mooncakes.io/docs/3tieto/cfcore
- Demo module `mooncf` (0.2.0): https://mooncakes.io/docs/3tieto/mooncf
- Demo Worker: https://mooncf-app.5kk.workers.dev

| Module / Package | Responsibility |
| --- | --- |
| `3tieto/cfcore` (`rt`, `socket`, `codec`, `crypto`) | Reusable shared foundation: async runtime, Cloudflare `sockets` transport, base64/hex, SHA-256/HMAC/PBKDF2/MD5, random numbers, and SASLprep |
| `3tieto/cfpg` (`@cfpg`) | PostgreSQL Wire Protocol v3 client: Startup/SSLRequest, Cleartext/MD5/SCRAM-SHA-256, Extended Query, transactions, and OID type decoding |
| `3tieto/cfvk` (`@cfvk`) | Valkey / Redis client (RESP3 only): incremental decoder, `HELLO 3`, KV/Hash/List/Set/ZSet/SCAN, pipelining, and `MULTI`/`EXEC` |
| `3tieto/mooncf` (`src/demo`) | Demo Worker functionality: `/pg`, `/valkey`, `/cache`, and baseline examples |
| `src/worker/socket.js` / `crypto.js` / `bytes.js` | Thin host glue exposed to wasm via JSPI |
| `tool/gen_valkey.mjs` / `gen_pg_types.mjs` | Generates `cfvk/cmd_generated.mbt` and `cfpg/type_generated.mbt` |

### Asynchronous Model

The library's public API is written in MoonBit `async fn`, for example `@pg.connect`, `PgClient::query`, `@valkey.connect`, `@valkey.set`, `@valkey.pipeline`. Host I/O and WebCrypto are wrapped with `WebAssembly.Suspending` on the JS side; the MoonBit side invokes them with a synchronous appearance, and V8 JSPI suspends and resumes the Wasm stack at the boundary. Worker export entry points drive async functions via `@rt.run_noraise(() => { ... })`.

### PostgreSQL Example

```moonbit
#export_name("pg_demo")
pub fn pg_demo(host : String, database : String, user : String, password : String) -> String {
  @rt.run_noraise(() => {
    let client = @pg.connect(
      host,
      port=5432,
      database=database,
      user=Some(user),
      password=Some(password),
      tls=@socket.TlsMode::StartTls,
      connect_timeout_ms=5000,
      timeout_ms=5000,
    ) catch {
      @pg.PgAuthError(msg) => return "PG_AUTH_ERROR: " + msg
      @pg.PgServerError(err) => return "PG_SERVER_ERROR: " + err.message
      @pg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: " + msg
    }
    defer client.close()
    let result = client.query(
      "SELECT $1::text AS name, $2::int AS n, $3::bool AS flag, $4::bytea AS data",
      params=[@pg.text("Hello"), @pg.int(42L), @pg.boolean(true), @pg.bytes(b"\x00\xff")],
    )
    let row = result.rows[0]
    let name = match row[0].as_text() { Some(s) => s; None => "" }
    "name=" + name + "|columns=" + result.column_names().join(",")
  })
}
```

Error catching is supported via `PgClientError` branches: `PgServerError(PgError)` carries SQLSTATE, detail, hint, constraint, table, and column; `query` parameters use the Extended Query protocol to prevent SQL injection; `begin` / `commit` / `rollback` control transactions.

### Valkey (RESP3) Example

```moonbit
let conn = @valkey.connect(host, port=6379, password=Some("secret"), timeout_ms=3000) catch {
  @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
}
defer conn.close()
let _ = @valkey.set(conn, "user:1", "hello", ex=Some(60L))
let value = @valkey.get(conn, "user:1")
let _ = @valkey.hset(conn, "user:1:profile", [("name", "moon"), ("lang", "zh")])
let profile = @valkey.hgetall(conn, "user:1:profile")
let replies = @valkey.pipeline(conn, [
  @valkey.args_incr("counter"),
  @valkey.args_get("user:1"),
])
let tx = @valkey.transaction(conn, [
  @valkey.args_set("tx:key", "a"),
  @valkey.args_append("tx:key", "b"),
  @valkey.args_get("tx:key"),
])
```

Common commands are wrapped in the `@valkey` package: `get`/`get_bytes`, `set`/`set_bytes`, `setnx`, `del`, `exists`, `expire`/`ttl`, `incr`/`incr_by`/`decr`, `mget`/`mset`, `hget`/`hset`/`hgetall`/`hdel`, `lpush`/`rpush`/`lpop`/`rpop`/`lrange`, `sadd`/`srem`/`smembers`/`sismember`, `zadd`/`zrem`/`zrange`/`zrange_with_scores`/`zscore`, `scan`/`scan_all`/`hscan`/`sscan`. Pipeline-friendly command builders are generated by `tool/gen_valkey.mjs` from `tool/valkey_commands.json` into `cfvk/cmd_generated.mbt`.

### Cache and Database Integration

`src/demo/cache_demo.mbt` first queries Valkey within the same MoonBit async flow; on a miss it connects to PostgreSQL to run `SELECT $1::text`, then writes the result into Valkey cache for 300 seconds. HTTP exposes only the home page `/`:

HTTP exposes only the home page `/`; MoonBit exports such as `pg_demo`, `valkey_*_demo`, and `cache_demo` remain in the module for library calls and unit/production verification.

### Code Generation and Testing

```sh
bun tool/gen_valkey.mjs            # Generate cfvk/cmd_generated.mbt
bun tool/gen_pg_types.mjs          # Generate cfpg/type_generated.mbt
bun tool/gen_valkey.mjs --check    # Check whether generated files are in sync
```

`./test.js` now includes the build, a static imports check for wasm, 46 MoonBit unit tests, byte bridge tests, a generated-file drift check, workerd baseline routing tests, and integration tests that auto-detect a local Valkey / PostgreSQL instance (explicitly marked as skipped when no service is running). Integration tests can be configured via environment variables: `VALKEY_HOST`, `VALKEY_PORT` (default `127.0.0.1:22100`), `PG_HOST`, `PG_PORT` (default `127.0.0.1:25432`), `PG_DATABASE`, `PG_USER`, `PG_PASSWORD`.

Example local test services:

```sh
redis-server --port 22100 --save '' --appendonly no --daemonize yes

docker run -d --name mooncf-pg -p 127.0.0.1:25432:5432 \
  -e POSTGRES_USER=demo -e POSTGRES_PASSWORD=local-secret -e POSTGRES_DB=demo \
  -e POSTGRES_INITDB_ARGS='--auth-host=scram-sha-256' postgres:19
```

The full demo wasm, after `moon-wasm-opt` optimization, is approximately 136.6 KB (48.8 KB Brotli) and includes PostgreSQL, SCRAM, MD5, RESP3, Valkey commands, and homepage version information.


Deployment uploads `index.js`, `wasm.js`, `bytes.js`, `socket.js`, `crypto.js`, and `mooncf.wasm` via `./dist.js`, and enables the `wasm_esm_integration_builtins` compatibility flag; connection parameters for `/pg`, `/valkey`, and `/cache` are passed as query parameters, so no additional bindings are required.

## 6. References

- [MoonBit Official Blog: JS String Builtins Support Notes](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit Official Documentation](https://docs.moonbitlang.com/en/latest/index.html)
- [mooncakes package pages](https://mooncakes.io/docs/3tieto/cfpg) / https://mooncakes.io/docs/3tieto/cfvk / https://mooncakes.io/docs/3tieto/cfcore
- [WebAssembly GC Proposal Repository](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins Proposal](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) Proposal](https://github.com/WebAssembly/js-promise-integration)
- [V8 Official Blog: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd Open-Source Repository](https://github.com/cloudflare/workerd)
- [Cloudflare Workers Documentation: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers Documentation: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf Live Demo](https://mooncf-app.5kk.workers.dev/)


## VII. License

MIT, see `LICENSE` at the repository root.
