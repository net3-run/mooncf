# cfcore

`3tieto/cfcore` is a low-level infrastructure package designed for Cloudflare Workers (`workerd` + MoonBit `wasm-gc`). It brings transport abstractions, a binary byte bridge, codecs, and cryptographic primitives together in a single module with no external dependency cycles, for reuse by `3tieto/cfpg`, `3tieto/cfvk`, and other protocol clients.

## Design Goals and Call Relationships

In the Workers environment, both TCP sockets and WebCrypto expose asynchronous Promise-based APIs, whereas Wasm modules export functions with synchronous signatures by default. `cfcore` bridges the two and, together with `WebAssembly.Suspending` and `WebAssembly.promising` on the JS side, leaves asynchronous waiting to V8's JSPI stack switching.

```mermaid
flowchart TD
  A["Higher-level protocol packages (cfpg / cfvk / user code)"] --> B["3tieto/cfcore/socket (Transport / TlsMode)"]
  A --> C["3tieto/cfcore/codec (Base64 / Hex)"]
  A --> D["3tieto/cfcore/crypto (WebCrypto / MD5)"]
  A -. "Optional cooperative scheduling" .-> E["3tieto/cfcore/rt (Deque coroutine scheduler)"]
  B --> F["src/worker/socket.js (cloudflare:sockets + JSPI)"]
  D --> G["src/worker/crypto.js (crypto.subtle)"]
```

Core protocol logic is written solely against the `Transport` trait, allowing an in-memory mock to be substituted in unit tests without having to start a real network environment every time.

## Installation and Imports

Install the module in the project directory:

```sh
moon add 3tieto/cfcore
```

Import the required subpackages in the `moon.pkg` file of each package that uses them:

```
import {
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
  "3tieto/cfcore/rt" @rt,
}
```

## Subpackage Responsibilities

| Subpackage | Core Exports and Capabilities | Underlying Implementation |
| --- | --- | --- |
| `3tieto/cfcore/socket` | `pub(open) trait Transport`, `CfTransport`, `TlsMode` (`Off` / `On` / `StartTls`, `from_int` / `to_int`), `bytes_to_latin1` / `latin1_to_bytes` | Host `cloudflare:sockets` + a character bridge using fixed-width UTF-16 code units |
| `3tieto/cfcore/codec` | `base64_encode` / `base64_decode` (strict 4-byte alignment and padding validation), `hex_encode` / `hex_decode`, `CodecError` | `moonbitlang/core/encoding/base64` and `encoding/hex` |
| `3tieto/cfcore/crypto` | `sha256`, `hmac_sha256`, `pbkdf2_sha256`, `random_bytes`, `normalize_password`, `md5` / `md5_hex` | Host WebCrypto + pure MoonBit MD5 |
| `3tieto/cfcore/rt` | `run`, `run_noraise`, `spawn`, `spawn_task`, `Task::wait`, `pause` | Single-threaded $O(1)$ cooperative scheduling based on `@deque.Deque` |

In pure JSPI scenarios, higher-level connection and query functions require no additional `async` annotation and can suspend directly at read/write boundaries. Import `3tieto/cfcore/rt` only as needed when subtasks must be split up for concurrent execution within MoonBit.

## Quick Example

Send and receive raw bytes using `@socket.CfTransport` and `@codec`:

```moonbit
let conn = @socket.connect(
  "127.0.0.1",
  8080,
  mode=@socket.TlsMode::from_int(tls_mode),
  timeout_ms=3000,
)
defer conn.close()
let _ = conn.write(b"PING\r\n")
if conn.read() is Some(chunk) {
  let _ = @codec.hex_encode(chunk)
}
```

To write your own in-memory mock for protocol testing, simply implement the open `@socket.Transport` trait directly.

## Host Glue Contract

The `socket` and `crypto` subpackages rely on the JS host to provide the corresponding functions via the `env` import table:

- `socket`: `env.socket_connect`, `socket_write`, `socket_read`, `socket_start_tls`, `socket_close`, `socket_set_timeout`, `socket_error`; see `src/worker/socket.js` in the repository.
- `crypto`: `env.crypto_random`, `crypto_sha256`, `crypto_hmac_sha256`, `crypto_pbkdf2_sha256`, `crypto_normalize`; see `src/worker/crypto.js` in the repository.

Asynchronous host functions must be wrapped with `WebAssembly.Suspending`, and binary payloads are passed back and forth as strings with one UTF-16 code unit per byte, preventing additional UTF-8 encoding/decoding from corrupting raw bytes. See `src/worker/wasm.js` and `src/worker/bytes.js` for implementation details.

## Development and Testing

Run checks and tests from the workspace root:

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfcore/codec -p 3tieto/cfcore/crypto -p 3tieto/cfcore/socket -p 3tieto/cfcore/rt
```

Do not pull `env.socket_*` or `env.crypto_*` host symbols into unit test paths that run independently; otherwise, the `moon test` runner may fail to instantiate because the host modules are missing.

## License

MIT; see `LICENSE` in the repository root.
