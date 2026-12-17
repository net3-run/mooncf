# mooncf

MoonBit `wasm-gc` ਅਤੇ ਸੁਤੰਤਰ `workerd` ਦਾ ਨਿਊਨਤਮ ਪ੍ਰਯੋਗਾਤਮਕ ਪ੍ਰੋਜੈਕਟ। ਅੱਜ ਤੱਕ HTTP ਰੂਟਿੰਗ, JS String Builtins ਜ਼ੀਰੋ-ਕੌਪੀ ਸਟ੍ਰਿੰਗਾਂ, JSPI ਅਸਿੰਕ੍ਰੋਨਸ `fetch` ਅਤੇ `cloudflare:sockets` TCP ਕਨੈਕਸ਼ਨ ਚੱਲ ਪਾਏ ਗਏ ਹਨ; ਆਪਟੀਮਾਈਜ਼ੇਸ਼ਨ ਤੋਂ ਬਾਅਦ `.wasm` ਦਾ ਆਕਾਰ 4.0 KB ਹੈ (Brotli ਕੰਪ੍ਰੈਸ਼ਨ ਤੋਂ ਬਾਅਦ 1.8 KB)।

ਇਸ ਬੇਸਲਾਈਨ ਉੱਤੇ, ਪ੍ਰੋਜੈਕਟ ਦਾ ਅਗਲਾ ਕਦਮ Cloudflare `connect()` 'ਤੇ ਅਧਾਰਤ, MoonBit `wasm-gc` ਲਈ ਵਰਤਣ ਯੋਗ PostgreSQL (Wire Protocol v3) ਅਤੇ Redis (RESP2 / RESP3) ਨੇਟਿਵ ਕਨੈਕਸ਼ਨ ਲਾਇਬ੍ਰੇਰੀਆਂ ਤਿਆਰ ਕਰਨਾ ਹੈ।

## ਇਕ, ਪਿਛੋਕੜ

Cloudflare Workers ਅਤੇ ਇਸਦਾ ਓਪਨ-ਸੋਰਸ ਰਨਟਾਈਮ `workerd` V8 Isolates ਉੱਤੇ ਚੱਲਦੇ ਹਨ, ਜੋ ਸਕ੍ਰਿਪਟ ਪੈਕੇਜ ਦੇ ਆਕਾਰ ਅਤੇ ਕੋਲਡ ਸਟਾਰਟ ਸਮੇਂ ਉੱਤੇ ਸਖ਼ਤ ਸੀਮਾਵਾਂ ਰੱਖਦੇ ਹਨ। ਅਜਿਹੇ ਵਾਤਾਵਰਣ ਵਿੱਚ ਗੈਰ-JavaScript ਭਾਸ਼ਾਵਾਂ ਦੀ ਵਰਤੋਂ ਪਹਿਲਾਂ ਮੁੱਖ ਤੌਰ 'ਤੇ ਤਿੰਨ ਗੱਲਾਂ ਵਿੱਚ ਰੁਕ ਜਾਂਦੀ ਸੀ:

- **ਰਨਟਾਈਮ ਆਕਾਰ**: ਗਾਰਬੇਜ ਕਲੈਕਸ਼ਨ ਵਾਲੀਆਂ ਭਾਸ਼ਾਵਾਂ (ਜਿਵੇਂ Go) ਨੂੰ ਆਮ ਤੌਰ 'ਤੇ ਰਨਟਾਈਮ ਅਤੇ GC ਦੋਵਾਂ ਨੂੰ `.wasm` ਵਿੱਚ ਸ਼ਾਮਲ ਕਰਨਾ ਪੈਂਦਾ ਹੈ, ਆਕਾਰ ਅਕਸਰ ਕਈ MB ਤੱਕ ਪਹੁੰਚ ਜਾਂਦਾ ਹੈ; Rust ਦਾ ਆਕਾਰ ਭਾਵੇਂ ਛੋਟਾ ਹੁੰਦਾ ਹੈ, ਪਰ ਬਿਜ਼ਨਸ ਲੌਜਿਕ ਵਿੱਚ ownership ਅਤੇ `wasm-bindgen` ਗਲੂ ਕੋਡ ਨੂੰ ਸੰਭਾਲਣਾ ਪੈਂਦਾ ਹੈ।
- **ਸਟ੍ਰਿੰਗ ਐਨਕੋਡਿੰਗ-ਡੀਕੋਡਿੰਗ ਓਵਰਹੈੱਡ**: ਪਰੰਪਰਾਗਤ Wasm ਵਿੱਚ ਨੇਟਿਵ ਸਟ੍ਰਿੰਗ ਟਾਈਪ ਨਹੀਂ ਹੁੰਦਾ, ਹਰ ਵਾਰ JS ਅਤੇ Wasm ਵਿਚਕਾਰ ਸਟ੍ਰਿੰਗ ਭੇਜਣ 'ਤੇ ਲੀਨੀਅਰ ਮੈਮੋਰੀ ਵਿੱਚ UTF-8 / UTF-16 ਰੂਪਾਂਤਰਣ ਅਤੇ ਮੈਮੋਰੀ ਕੌਪੀ ਕਰਨੀ ਪੈਂਦੀ ਹੈ।
- **ਅਸਿੰਕ੍ਰੋਨਸ I/O ਅਨੁਕੂਲਨ**: ਐਜ ਲੌਜਿਕ ਵਿੱਚ `fetch` ਅਤੇ ਨੈੱਟਵਰਕ ਕਨੈਕਸ਼ਨਾਂ ਦੀ ਬਹੁਤ ਵਰਤੋਂ ਹੁੰਦੀ ਹੈ, ਪਰੰਪਰਾਗਤ ਸਿੰਕ੍ਰੋਨਸ Wasm ਸਿੱਧਾ JS `Promise` ਦੀ ਉਡੀਕ ਨਹੀਂ ਕਰ ਸਕਦਾ, ਅਤੇ Asyncify ਇੰਸਟਰੂਮੈਂਟੇਸ਼ਨ ਵਰਤਣ ਨਾਲ ਬਿਲਡ ਆਕਾਰ ਹੋਰ ਵਧ ਜਾਂਦਾ ਹੈ।

MoonBit ਅਤੇ ਤਿੰਨ WebAssembly ਵਿਸ਼ੇਸ਼ਤਾਵਾਂ ਨੇ ਇਨ੍ਹਾਂ ਤਿੰਨਾਂ ਕਿਸਮਾਂ ਦੀਆਂ ਸਮੱਸਿਆਵਾਂ ਨੂੰ ਇਕੱਠੇ ਹੱਲ ਕਰ ਦਿੱਤਾ ਹੈ:

- **WasmGC**: ਆਬਜੈਕਟ ਲੇਆਉਟ ਅਤੇ ਗਾਰਬੇਜ ਕਲੈਕਸ਼ਨ ਦੀ ਜ਼ਿੰਮੇਵਾਰੀ ਸਿੱਧੀ ਹੋਸਟ V8 ਇੰਜਣ ਨੂੰ ਸੌਂਪ ਦਿੱਤੀ ਜਾਂਦੀ ਹੈ, `.wasm` ਵਿੱਚ ਰਨਟਾਈਮ ਪੈਕ ਕਰਨ ਦੀ ਲੋੜ ਨਹੀਂ ਰਹਿੰਦੀ।
- **JS String Builtins**: `wasm:js-string` ਅਤੇ `wasm:js/string-constants` ਰਾਹੀਂ, MoonBit `String` ਸਿੱਧਾ V8 ਦੇ JS ਸਟ੍ਰਿੰਗ ਆਬਜੈਕਟਾਂ ਨਾਲ ਮੈਪ ਹੁੰਦਾ ਹੈ, ਜਿਸ ਨਾਲ ਪੈਰਾਮੀਟਰਾਂ ਅਤੇ ਰਿਟਰਨ ਮੁੱਲਾਂ ਦੀ ਜ਼ੀਰੋ-ਕੌਪੀ ਟ੍ਰਾਂਸਫਰ ਸੰਭਵ ਹੁੰਦੀ ਹੈ।
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` ਅਤੇ `WebAssembly.promising` ਰਾਹੀਂ, V8 Wasm ਕਾਲ ਸਟੈਕ ਨੂੰ ਸਸਪੈਂਡ ਅਤੇ ਰਿਜ਼ਿਊਮ ਕਰਦਾ ਹੈ, ਜਿਸ ਨਾਲ MoonBit ਆਮ ਸਿੰਕ੍ਰੋਨਸ ਲਿਖਤ ਰਾਹੀਂ ਹੋਸਟ ਦੀਆਂ ਅਸਿੰਕ੍ਰੋਨਸ APIਆਂ ਕਾਲ ਕਰ ਸਕਦਾ ਹੈ।

ਸ਼ੁਰੂਆਤੀ `workerd` ਸਟੈਟਿਕ `.wasm` ਮੋਡੀਊਲ ਲੋਡ ਕਰਦੇ ਸਮੇਂ JS String Builtins ਲਈ ਲੋੜੀਂਦੇ ਕੰਪਾਈਲੇਸ਼ਨ ਵਿਕਲਪ ਨਹੀਂ ਦਿੰਦਾ ਸੀ, ਜਿਸ ਕਾਰਨ `wasm:js-string` ਵਾਲੇ ਮੋਡੀਊਲ ਦੇ ਇੰਸਟੈਂਸ਼ਨ ਵਿੱਚ ਅਸਫਲਤਾ ਹੁੰਦੀ ਸੀ। ਨਵੇਂ `workerd` (ਇਸ ਲੇਖ ਵਿੱਚ ਜਾਂਚਿਆ ਸੰਸਕਰਣ `workerd@1.20261216.1` / V8 `16.0.141.12`) ਵਿੱਚ `wasm_esm_integration_builtins` ਕੰਪੈਟਿਬਿਲਿਟੀ ਫਲੈਗ ਜੋੜਿਆ ਗਿਆ ਹੈ ਅਤੇ ਨੇਟਿਵ JSPI ਵੀ ਉਪਲਬਧ ਕਰਵਾਇਆ ਗਿਆ ਹੈ, ਜਿਸ ਨਾਲ ਇਹ ਸੰਯੋਜਨ ਸਥਾਨਕ ਅਤੇ ਆਨਲਾਈਨ ਦੋਵਾਂ ਵਾਤਾਵਰਣਾਂ ਵਿੱਚ ਪੂਰੀ ਤਰ੍ਹਾਂ ਚੱਲ ਸਕਦਾ ਹੈ।

## ਦੋ, ਟੀਚੇ

1. ਇੱਕ ਅਜਿਹਾ ਨਿਊਨਤਮ ਪ੍ਰੋਜੈਕਟ ਟੈਂਪਲੇਟ ਪ੍ਰਦਾਨ ਕਰਨਾ ਜੋ MoonBit `wasm-gc` + `workerd` ਦਾ ਹੋਵੇ ਅਤੇ ਜਿਸ ਨੂੰ ਸਿੱਧਾ ਵੰਡਿਆ ਅਤੇ ਮੁੜ ਵਰਤਿਆ ਜਾ ਸਕੇ।
2. `JS String Builtins` ਦਾ ASCII, ਚੀਨੀ ਅਤੇ Emoji ਪ੍ਰਾਕਸੀ-ਪੇਅਰਾਂ ਵਿੱਚ ਜ਼ੀਰੋ-ਕੌਪੀ ਆਪਸੀ ਸੰਚਾਲਨ ਦੀ ਪੁਸ਼ਟੀ ਕਰਨਾ।
3. JSPI ਬ੍ਰਿਜ ਰਾਹੀਂ ਅਸਿੰਕ੍ਰੋਨਸ `fetch` ਅਤੇ `cloudflare:sockets` ਦੇ ਆਉਟਬਾਊਂਡ TCP ਕਨੈਕਸ਼ਨਾਂ ਦੀ ਪੁਸ਼ਟੀ ਕਰਨਾ।
4. `moon-wasm-opt` ਦੇ ਆਕਾਰ-ਘਟਾਉਣ ਵਾਲੇ ਪੈਰਾਮੀਟਰ, ਸਥਾਨਕ ਆਟੋਮੇਟਿਡ ਟੈਸਟ ਅਤੇ Cloudflare API ਰਿਲੀਜ਼ ਸਕ੍ਰਿਪਟ ਪ੍ਰਦਾਨ ਕਰਨਾ, ਤਾਂ ਜੋ ਅਗਲੇ ਪੜਾਅ ਵਿੱਚ PostgreSQL / Redis ਕਨੈਕਸ਼ਨ ਲਾਇਬ੍ਰੇਰੀਆਂ ਤਿਆਰ ਕਰਨ ਲਈ ਮਜ਼ਬੂਤ ਨੀਂਹ ਰੱਖੀ ਜਾ ਸਕੇ।

## ਤਿੰਨ, ਸੰਰਚਨਾ ਅਤੇ ਟੂਲਚੇਨ

### ਕਾਲ ਸੰਬੰਧ

```mermaid
flowchart TD
    Client["HTTP Client (curl / ਬ੍ਰਾਊਜ਼ਰ)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP ਰੂਟਿੰਗ"]
        WasmJS["src/worker/wasm.js — JSPI ਪੈਕੇਜਿੰਗ (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"ਐਕਸਪੋਰਟ ਕੀਤੇ ਫੰਕਸ਼ਨ ਕਾਲ ਕਰੋ"| WasmJS
        WasmJS <-->|"ਜ਼ੀਰੋ-ਕੌਪੀ String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI ਸਸਪੈਂਡ/ਰਿਜ਼ਿਊਮ)"| Upstream
        Wasm -.->|"env.tcp (JSPI ਸਸਪੈਂਡ/ਰਿਜ਼ਿਊਮ)"| TcpJS
    end

    TcpJS -->|"connect() ਆਉਟਬਾਊਂਡ TCP"| TcpSrv["TCP ਸੇਵਾ (127.0.0.1:19999 / ਪਬਲਿਕ ਨੈੱਟਵਰਕ)"]
```

`index.js` ਰਿਕਵੈਸਟਾਂ ਪ੍ਰਾਪਤ ਕਰਨ ਅਤੇ ਰੂਟਾਂ ਨੂੰ ਡਿਸਟ੍ਰੀਬਿਊਟ ਕਰਨ ਦੀ ਜ਼ਿੰਮੇਵਾਰੀ ਸੰਭਾਲਦਾ ਹੈ, `wasm.js` `.wasm` ਨੂੰ ਇੰਸਟੈਂਸ਼ਨ ਕਰਨ ਅਤੇ JSPI ਰਾਹੀਂ ਅਸਿੰਕ੍ਰੋਨਸ ਸਮਰੱਥਾਵਾਂ ਨੂੰ ਬ੍ਰਿਜ ਕਰਨ ਦੀ ਜ਼ਿੰਮੇਵਾਰੀ ਸੰਭਾਲਦਾ ਹੈ, ਜਦਕਿ ਸਟ੍ਰਿੰਗ ਪ੍ਰੋਸੈਸਿੰਗ ਅਤੇ ਨਤੀਜਿਆਂ ਦੀ ਸੰਯੋਜਨ ਪ੍ਰਕਿਰਿਆ `_build/mooncf.wasm` ਵਿੱਚ ਚੱਲਦੀ ਹੈ।

### ਡਾਇਰੈਕਟਰੀ ਸੂਚੀ

**MoonBit ਸੋਰਸ ਕੋਡ (`src/`)**

- `src/moon.pkg`: ਰੂਟ ਪੈਕੇਜ ਕੌਨਫਿਗਰੇਸ਼ਨ, `foreign_library` ਟਾਈਪ ਅਤੇ `wasm-gc` ਲਿੰਕ ਵਿਕਲਪਾਂ ਨੂੰ ਘੋਸ਼ਿਤ ਕਰਦਾ ਹੈ
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` ਐਕਸਪੋਰਟ ਕਰਦਾ ਹੈ
- `src/text/`: `text.mbt` ਅਤੇ `moon.pkg`, ਸਟ੍ਰਿੰਗ ਜੋੜ ਅਤੇ Unicode ਵਿਸ਼ਲੇਸ਼ਣ
- `src/fetch/`: `fetch.mbt` ਅਤੇ `moon.pkg`, `env.fetch` ਨੂੰ ਇੰਪੋਰਟ ਕਰਕੇ ਰਿਸਪਾਂਸ ਸੰਖੇਪ ਵਾਪਸ ਕਰਦਾ ਹੈ
- `src/tcp/`: `tcp.mbt` ਤੇ `moon.pkg`, `env.tcp` ਏਨਪੁੱਟ ਕਰਕੇ TCP ਜਵਾਬ ਸੰਖੇਪ ਵਾਪਸ ਕਰਦਾ ਹੈ

**Worker ਮੇਜ਼ਬਾਨ ਹਰਾ (`src/worker/`)**

- `src/worker/index.js`: `workerd` ਇੰਟਰੀ ਤੇ HTTP ਰਾਵਟ
- `src/worker/wasm.js`: wasm ਨੂੰ ਇੰਸਟੈਂਸੀਏਟ ਕਰਕੇ, JSPI ਨਾਲ `fetch` / `tcp` ਘੋਹਿੰਦਾ ਹੈ
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` ਪੜ੍ਹਨ-ਲਿਖਣ ਲਾਗੂ ਕਰਾਰ
- `src/worker/upstream.js`: `scheduler.wait()` ਵਿਰਾਮ ਵਾਲਾ ਉਪ-ਸਤ੍ਰੀਮ Worker

**ਸੈੱਟਿੰਗਾਂ ਤੇ ਸਕ੍ਰਿਪਟਾਂ (ਮੂਲ ਡਾਇਰੈਕਟਰੀ ਤੇ `lib/`)**

- `workerd.capnp`: ਸਥਾਨਕ ਸੁਤੰਤਰ `workerd` ਸੈੱਟਿੰਗ
- `moon.mod`, `package.json`: MoonBit ਮਾਡਿਊਲ ਤੇ Bun ਡਿਪੈਂਡੈਂਸੀ ਸੂਚੀ
- `build.js` / `lib/build.js`: MoonBit ਕੰਪਾਈਲ, `moon-wasm-opt` ਸੰਪੀੜਨ ਤੇ Brotli ਆਕਾਰ ਹਿਸਾਬ
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: ਸਥਿਰ imports ਜਾਂਚ ਤੇ `workerd` ਇੰਟੀਗ੍ਰੇਸ਼ਨ ਟੈਸਟ
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: ਸਥਾਨਕ `workerd` ਤੇ TCP echo ਸੇਵਾ ਚਲਾਉਣਾ
- `dist.js` / `lib/cloudflare.js`: Cloudflare API ਰਾਹੀਂ Worker ਆਪਲੋਡ ਕਰਕੇ ਆਨਲਾਈਨ ਪ੍ਰਮਾਣਿਕਤਾ

### ਟੂਲਚੇਈਨ ਵਰਜਨ

| ਟੂਲ | ਵਰਜਨ |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## ਚਾਰ, ਕਦਮ-ਦਰ-ਕਦਮ ਹੱਥ ਨਾਲ

### ਪਹਿਲਾ ਪੜਾਅ: ਪਹਿਲਾਂ ਚਲਾਉਣਾ

ਡਿਪੈਂਡੈਂਸੀ ਪੇਸ਼ ਕਰਨ ਤੋਂ ਬਾਅਦ `./test.js` ਚਲਾਓ, ਪੁਸ਼ਟੀ ਕਰੋ ਕਿ ਮਸ਼ੀਨ 'ਤੇ MoonBit, Bun ਤੇ `workerd` ਸਭ ਠੀਕ-ਠਾਕ ਮਿਲ ਕੇ ਕੰਮ ਕਰਦੇ ਹਨ:

```sh
bun install
./test.js
```

ਟੈਸਟ ਪਾਸ ਹੋਣ 'ਤੇ ਆਊਟਪੁੱਟ ਇੰਦਾ:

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

ਜੇ ਮੈਨੂਅਲੀ ਹਰ ਰਾਊਟ ਦਾ ਪੁੱਛਿਆ ਕਰਨਾ ਹੋਵੇ, `./dev.js` ਚਲਾ ਕੇ ਸਥਾਨਕ ਸੇਵਾ ਸ਼ੁਰੂ ਕਰ ਸਕਦੇ ਹੋ। ਇਹ ਸਕ੍ਰਿਪਟ ਇਕੋ ਵੇਲੇ `127.0.0.1:8787` (HTTP) ਤੇ `127.0.0.1:19999` (TCP echo) ਉੱਤੇ ਸੁਣਦਾ ਹੈ:

```sh
./dev.js
```

ਬਾਅਦ ਵਿੱਚ `curl` ਨਾਲ ਇੰਟਰਫੇਸ ਦੀ ਪਰੀਖਿਆ ਕਰ ਸਕਦੇ ਹੋ:

```sh
# ਰਨਟਾਈਮ, ਐਕਸਪੋਰਟ ਫੰਕਸ਼ਨ ਤੇ JSPI ਸਹਾਇਤਾ ਹਾਲਤ
curl http://127.0.0.1:8787/

# ਚੀਨੀ ਪੈਰਾਮੀਟਰ ਪਾ ਕੇ ਸਲਾਮਤੀ ਸਤਰ ਵਾਪਸ ਕਰਨਾ
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, ਚੀਨੀ ਤੇ Emoji ਮਿਸ਼ਰਤ ਸਤਰ ਐਨਾਲਿਸਿਸ
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST ਬਹੁ-ਲਾਈਨ ਟੈਕਸਟ ਅੱਗ-ਪਿੱਛੇ
curl -X POST --data-binary 'line1
ਨਮਸਤੇ 👋' http://127.0.0.1:8787/echo

# JSPI ਰਾਹੀਂ ਅਸਿੰਕ੍ਰੋਨਸ ਉਪ-ਸਤ੍ਰੀਮ ਵਿਰਾਮ ਇੰਟਰਫੇਸ
curl 'http://127.0.0.1:8787/fetch'

# JSPI ਤੇ connect() ਰਾਹੀਂ ਸਥਾਨਕ 19999 ਪੋਰਟ 'ਤੇ TCP echo ਸੇਵਾ
curl 'http://127.0.0.1:8787/tcp'

# TCP ਰਾਹੀਂ example.com:80 'ਤੇ ਮੂਲ HTTP/1.0 ਬੇਨਤੀ ਭੇਜਣਾ
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

ਰਿਪੋ ਕੋਡ <https://mooncf-app.5kk.workers.dev/> 'ਤੇ ਵੀ ਡਿਪਲਾਏ ਹੈ, ਉਪਰੋਕਤ ਕਮਾਂਡ ਵਿੱਚ `http://127.0.0.1:8787` ਦੀ ਜਗ੍ਹਾ ਆਨਲਾਈਨ ਐਡਰੇਸ ਪਾ ਕੇ ਸਿੱਧਾ ਆਉਣਾ ਸੰਭਵ ਹੈ (ਆਨਲਾਈਨ TCP ਦੀਆਂ ਸੀਮਾਵਾਂ ਬਾਰੇ 4ਵੇਂ ਪੜਾਅ ਦੀ ਜਾਂਚ ਕਰੋ)।

### ਦੂਜਾ ਪੜਾਅ: ਸਤਰ ਜ਼ੀਰੋ-ਕਾਪੀ (JS String Builtins)

JS String Builtins ਨਾ ਹੋਣ 'ਤੇ, JS ਤੇ Wasm ਵਿਚਕਾਰ ਸਤਰਾਂ ਦਾ ਏਅਰਚੇਂਜ ਲੀਨੀਅਰ ਮੈਮੋਰੀ ਰਾਹੀਂ ਕੋਡਿੰਗ ਬਦਲਾਅ ਤੇ ਕਾਪੀ ਤੋਂ ਲੰਘਦਾ ਹੈ। ਇਹ ਖਾਸੀਅਤ ਚਾਲੂ ਕਰਨ 'ਤੇ, MoonBit ਦਾ `String` ਸਿੱਧਾ V8 ਦੇ ਮੂਲ JS ਸਤਰ ਰਫਰੰਸ ਨਾਲ ਜੁੜਦਾ ਹੈ, ਫੰਕਸ਼ਨ ਪੈਰਾਮੀਟਰ, ਰਿਟਰਨ ਤੇ ਸਤਰ ਜੋੜਨ ਵਿੱਚ ਵੀ ਲੀਨੀਅਰ ਮੈਮੋਰੀ ਕਾਪੀ ਨਹੀਂ ਹੁੰਦੀ।

ਮੂਲ ਪੈਕੇਜ ਕਨਫਿਗ ਫਾਈਲ `src/moon.pkg` ਇੰਦੀ ਹੈ:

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

`foreign_library` ਦਾ ਮਤਲਬ ਹੈ ਕਿ ਮੂਲ ਪੈਕੇਜ ਮੇਜ਼ਬਾਨ ਵੱਲੋਂ ਕਾਲ ਕਰਨ ਲਈ ਲਾਇਬ੍ਰੇਰੀ ਮਾਡਿਊਲ ਵਜੋਂ ਕੰਪਾਈਲ ਹੁੰਦਾ ਹੈ। ਸਬ-ਪੈਕੇਜ `src/text/moon.pkg`, `src/fetch/moon.pkg` ਤੇ `src/tcp/moon.pkg` ਨੂੰ `pkgtype(kind: "library")` ਵਜੋਂ ਦੱਸਿਆ ਗਿਆ ਹੈ, ਤੇ ਉਹਨਾਂ ਵਿੱਚ ਇੰਦੇ ਹੀ `wasm-gc` ਲਿੰਕਿੰਗ ਚੋਣਾਂ ਹਨ।

`src/app.mbt` `#export_name(...)` ਰਾਹੀਂ ਇੰਟਰੀ ਫੰਕਸ਼ਨ ਐਕਸਪੋਰਟ ਕਰਦਾ ਹੈ, `src/text/text.mbt` ਸਿੱਧੇ ਤੌਰ 'ਤੇ ਮਿਆਰੀ ਸਤਰ ਮੈਥਡ ਵਰਤਦਾ ਹੈ:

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

`"Hello 世界 👋"` ਪਾਉਣ 'ਤੇ, `/analyze` ਵਾਪਸ `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` ਦਿੰਦਾ ਹੈ। Emoji `👋` 2 UTF-16 ਕੋਡ ਯੂਨਿਟ ਲੈਂਦਾ ਹੈ, ਇਸ ਲਈ `length()` `11` ਹੈ, Unicode ਕੋਡ ਪੁਆਇੰਟ ਅਨੁਸਾਰ `char_length()` `10` ਹੈ, ਤੇ `rev()` ਸੁਰਾਗ ਜੋੜਿਆਂ ਨੂੰ ਵੀ ਟੁੱਟਣ ਦਿੰਦਾ ਨਹੀਂ।

ਮੇਜ਼ਬਾਨ ਪਾਸੇ `workerd.capnp` ਵਿੱਚ ਕੰਪੈਟਿਬਿਲਿਟੀ ਫਲੈਗ ਚਾਲੂ ਕਰਨਾ ਚਾਹੀਦਾ ਹੈ:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

ਜੇ ਇਹ ਫਲੈਗ ਨਾ ਹੋਵੇ, ਤਾਂ `workerd` `wasm:js-string` ਨੂੰ ਸਾਧਾਰਨ import ਵਜੋਂ ਖੋਜੇਗਾ, ਜਿਸ ਨਾਲ ਇੰਸਟੈਂਸੀਏਸ਼ਨ ਫੇਲ ਹੋਵੇਗੀ।

`lib/wasm.js` ਨਾਲ `_build/mooncf.wasm` ਚੇਕ ਕਰਨ 'ਤੇ ਸਾਰੇ ਸਥਿਰ imports ਦਿਖਦੇ ਹਨ:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 ਸਤਰ ਸਥਿਰਾਂਤ ਗਲੋਬਲ
```

ਜਦੋਂ `workerd` ਰਨਟਾਈਮ 'ਤੇ `GET /` ਆਵੇ, ਤਾਂ `WebAssembly.Module.imports()` ਸਿਰਫ਼ `env` ਵਾਪਸ ਕਰੇਗਾ, ਕਿਉਂਕਿ builtins ਤੇ ਸਤਰ ਸਥਿਰਾਂਤ embedder ਵੱਲੋਂ ਸਿੱਧੇ ਦਿੱਤੇ ਜਾ ਚੁੱਕੇ ਹਨ।

### ਤੀਜਾ ਪੜਾਅ: ਅਸਿੰਕ੍ਰੋਨਸ `fetch` (JSPI)

`moonbitlang/core/async` ਵਿੱਚ ਇਸ ਸਮੇਂ `wasm-gc` ਈਵੰਟ ਲੂਪ ਲਾਗੂ ਨਹੀਂ ਹੈ, `@async.sleep` ਸਿੱਧਾ ਕਾਲ ਕਰਨ 'ਤੇ `sleep() is unimplemented on WASM backend` ਰਿਪੋਰਟ ਹੁੰਦਾ ਹੈ। ਇਹ ਪ੍ਰੋਜੈਕਟ JSPI ਰਾਹੀਂ ਅਸਿੰਕ੍ਰੋਨਸ I/O ਜੋੜਦਾ ਹੈ: MoonBit ਪਾਸੇ ਸਿੰਕ੍ਰੋਨਸ ਫੰਕਸ਼ਨ ਲਿਖਤ ਰਹਿੰਦੀ ਹੈ, ਰੁਕਾਵਟ ਦੇ ਸਮੇਂ V8 Wasm ਕਾਲ ਸਟੈਕ ਨੂੰ ਸਸਪੈਂਡ ਤੇ ਰਿਸਟੋਰ ਕਰਦਾ ਹੈ।

ਪਹਿਲਾਂ `src/fetch/fetch.mbt` ਵਿੱਚ ਸਿੰਕ੍ਰੋਨਸ ਸਿਗਨੇਚਰ ਅਨੁਸਾਰ ਹੋਸਟ ਇੰਪੋਰਟ ਫੰਕਸ਼ਨ `env.fetch` ਦਾ ਕਥਨ ਲਿਖੋ:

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

ਫਿਰ `src/worker/wasm.js` ਵਿੱਚ JSPI ਵ੍ਰੈਪਿੰਗ ਸਜਾਓ: ਅਸਿੰਕ੍ਰੋਨਸ ਇੰਪੋਰਟ ਨੂੰ `WebAssembly.Suspending` ਨਾਲ ਵ੍ਰੈਪ ਕਰੋ, ਅਸਿੰਕ੍ਰੋਨਸ ਐਂਟਰੀ ਨੂੰ `WebAssembly.promising` ਰਾਹੀਂ `Promise` ਵਾਪਸ ਕਰਨ ਵਾਲੇ ਫੰਕਸ਼ਨ ਵਜੋਂ ਐਕਸਪੋਰਟ ਕਰੋ:

```js
const imports = {
  env: {
    fetch: new WebAssembly.Suspending(async (path) => {
      const response = await env.UPSTREAM.fetch(new Request("http://upstream" + path));
      return await response.text();
    }),
    tcp: new WebAssembly.Suspending(async (host, port, request) => {
      try {
        return await tcpExchange(host, port, request);
      } catch (error) {
        return "TCP_ERROR: " + String(error?.message ?? error);
      }
    }),
  },
};
const instance = new WebAssembly.Instance(wasmModule, imports);
const ex = instance.exports;
return {
  hello: ex.hello,
  analyze: ex.analyze,
  fetchSummary: WebAssembly.promising(ex.fetch_summary),
  tcpExchange: WebAssembly.promising(ex.tcp_exchange),
};
```

ਸਸਪੈਂਡ ਅਤੇ ਰਿਜ਼ਿਊਮ ਪ੍ਰਕਿਰਿਆ ਦੀ ਪੁਸ਼ਟੀ ਕਰਨ ਲਈ, `src/worker/upstream.js` ਵਿੱਚ `await scheduler.wait(ms)` ਦੀ ਵਰਤੋਂ ਕਰਕੇ ਅਸਲ ਅਸਿੰਕ੍ਰੋਨਸ ਦੇਰੀ ਬਣਾਓ:

```js
export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname !== "/delay") {
      return Response.json({ error: "not_found" }, { status: 404 });
    }
    const ms = Number(url.searchParams.get("ms") ?? 200);
    const body = url.searchParams.get("text") ?? "upstream ok";
    await scheduler.wait(ms);
    return new Response(body, {
      headers: { "content-type": "text/plain; charset=utf-8" },
    });
  },
};
```

`/fetch?path=/delay?ms=300&text=...` ਦੀ ਬੇਨਤੀ ਕਰਨ ’ਤੇ, V8 `fetchSummary` ਰਾਹੀਂ Wasm ਵਿੱਚ ਦਾਖ਼ਲ ਹੁੰਦਾ ਹੈ, `host_fetch` ਕਾਲ ਕਰਦਾ ਹੈ ਅਤੇ `Suspending` ਇੰਪੋਰਟ ਨਾਲ ਮੇਲ ਖਾਣ ’ਤੇ ਮੌਜੂਦਾ ਸਟੈਕ ਫ੍ਰੇਮ ਸਸਪੈਂਡ ਕਰ ਦਿੰਦਾ ਹੈ; ਜਦੋਂ `upstream.js` ਦਾ ਜਵਾਬ ਵਾਪਸ ਆਉਂਦਾ ਹੈ, V8 ਸਟੈਕ ਫ੍ਰੇਮ ਨੂੰ ਰਿਜ਼ਿਊਮ ਕਰਕੇ `summarize` ਨੂੰ ਅੱਗੇ ਚਲਾਉਂਦਾ ਹੈ ਅਤੇ ਅੰਤ ਵਿੱਚ `Promise` ਫੁਲਫਿਲ ਕਰਦਾ ਹੈ।

### ਚਰਨ 4: ਨੇਟਿਵ TCP (`cloudflare:sockets`)

ਆਉਟਬਾਊਂਡ TCP ਉਹੀ JSPI ਮਕੈਨਿਜ਼ਮ ਵਰਤਦਾ ਹੈ। `src/tcp/tcp.mbt` ਵਿੱਚ `host_tcp` ਇੰਪੋਰਟ ਦਾ ਕਥਨ ਲਿਖੋ ਅਤੇ ਪਹਿਲੇ 64 ਅੱਖਰ ਕੱਟ ਕੇ ਸਾਰ ਵਾਪਸ ਕਰੋ:

```moonbit
///|
fn host_tcp(host : String, port : Int32, request : String) -> String = "env" "tcp"

///|
pub fn exchange(host : String, port : Int32, request : String) -> String {
  let response = host_tcp(host, port, request)
  let size = response.length()
  let preview = response.clamped_view(start=0, end=64).to_owned()
  "moonbit-tcp(" + preview + ") size=" + size.to_string()
}
```

`src/worker/tcp.js` Cloudflare Workers ਦਾ `connect()` ਕਾਲ ਕਰਕੇ ਕਨੈਕਸ਼ਨ ਸਥਾਪਤ ਕਰਦਾ ਹੈ ਅਤੇ ਸਟ੍ਰੀਮ ਡੇਟਾ ਪੜ੍ਹ-ਲਿਖਦਾ ਹੈ; ਇੱਕ ਵਾਰੀ ਪੜ੍ਹਨ ਦੀ ਵੱਧ ਤੋਂ ਵੱਧ ਸੀਮਾ `MAX_BYTES = 65536` ਹੈ, ਅਤੇ ਅੰਤ ਵਿੱਚ `finally` ਵਿੱਚ socket ਬੰਦ ਕੀਤਾ ਜਾਂਦਾ ਹੈ:

```js
import { connect } from "cloudflare:sockets";

const socket = connect({ hostname: host, port }, { secureTransport: "off" });
try {
  await socket.opened;
  const writer = socket.writable.getWriter();
  await writer.write(encoder.encode(request));
  const reader = socket.readable.getReader();
  ...
} finally {
  socket.close();
}
```

`src/worker/wasm.js` ਵਿੱਚ `tcpExchange` ਲਈ `try/catch` ਲੱਗਿਆ ਹੋਇਆ ਹੈ; ਕਨੈਕਸ਼ਨ-ਜੋੜ ਬਹੁਤਾਈ ਮਿਲਣ ’ਤੇ MoonBit ਨੂੰ `"TCP_ERROR: <ਤਰੁੱਟੀ-ਸੰਦੇਸ਼>"` ਵਾਪਸ ਕੀਤਾ ਜਾਂਦਾ ਹੈ।

ਸਥਾਨਕ ਚਾਲੂ ਕਰਨ ਲਈ `workerd` ਨੂੰ ਲੋਕਲ ਲੂਪਬੈਕ ਅਤੇ ਨੈੱਟਵਰਕ ਤੱਕ ਪਹੁੰਚ ਦੀ ਆਗਿਆ ਦੇਣੀ ਪਵੇਗੀ। `workerd.capnp` ਵਿੱਚ `internet` ਸਰਵਿਸ ਕਾਨਫ਼ਿਗਰ ਕੀਤੀ ਗਈ ਹੈ:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

ਸੰਬੰਧਿਤ `lib/tcp-server.js` `127.0.0.1:19999` ’ਤੇ ਸੁਣਦਾ ਹੈ; ਡੇਟਾ ਮਿਲਣ ’ਤੇ `"echo:" + payload` ਵਾਪਸ ਲਿਖਦਾ ਹੈ ਅਤੇ ਕਨੈਕਸ਼ਨ ਬੰਦ ਕਰ ਦਿੰਦਾ ਹੈ। ਸਥਾਨਕ ਸੁਤੰਤਰ `workerd` ਅਧੀਨ `/tcp` ਦੇ ਸਾਰੇ ਟੈਸਟ ਪਾਸ ਹੋ ਜਾਂਦੇ ਹਨ; ਮੌਜੂਦਾ ਟੈਸਟ ਖਾਤੇ ’ਤੇ Cloudflare ਆਨਲਾਈਨ `connect()` ਕਾਲ ਕਰਨ ’ਤੇ `TCP_ERROR: proxy request failed` ਵਾਪਸ ਆਉਂਦਾ ਹੈ, ਇਸ ਲਈ `./dist.js` ਡਿਫਾਲਟ ਤੌਰ ’ਤੇ ਆਨਲਾਈਨ TCP ਜਾਂਚ ਸਕਿਪ ਕਰਦਾ ਹੈ, ਜਿਸਨੂੰ `CF_TEST_TCP=1 ./dist.js` ਨਾਲ ਜ਼ਬਰਦਸਤੀ ਚਲਾਇਆ ਜਾ ਸਕਦਾ ਹੈ।

### ਚਰਨ 5: ਆਕਾਰ-ਅਨੁਕੂਲਨ (`moon-wasm-opt`)

`lib/build.js` `release` ਕੰਪਾਈਲੇਸ਼ਨ ਤੋਂ ਬਾਅਦ MoonBit ਟੂਲਚੇਨ ਵਿੱਚ ਸ਼ਾਮਲ `moon-wasm-opt` (Binaryen 125) ਨੂੰ ਕਾਲ ਕਰਕੇ ਦੂਜਾ ਅਨੁਕੂਲਨ ਕਰਦਾ ਹੈ:

| ਪੜਾਅ | ਆਕਾਰ |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB ਦੀ ਕਮੀ, 35.9% ਘਟਾਅ) |
| Brotli ਕੰਪ੍ਰੈਸ਼ਨ ਤੋਂ ਬਾਅਦ | `1.8 KB` |

ਵਰਤੇ ਗਏ ਕਮਾਂਡ ਇਸ ਤਰ੍ਹਾਂ ਹਨ:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

ਪੈਰਾਮੀਟਰਾਂ ਦੇ ਕਾਰਜਾਂ ਨੂੰ ਤਿੰਨ ਸਮੂਹਾਂ ਵਿੱਚ ਵੰਡਿਆ ਗਿਆ ਹੈ:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, ਰੈਫ਼ਰੈਂਸ ਟਾਈਪ ਅਤੇ ਮਲਟੀ-ਰਿਟਰਨ ਸਪੋਰਟ ਚਾਲੂ ਕਰੋ।
- `-O4 --converge`: ਸਭ ਤੋਂ ਉੱਚੇ ਪੱਧਰ ਦਾ ਅਨੁਕੂਲਨ ਕਰੋ ਅਤੇ ਦੁਹਰਾਓ ਜਦੋਂ ਤੱਕ ਆਕਾਰ ਬਦਲਣਾ ਬੰਦ ਨਾ ਹੋ ਜਾਵੇ।
- `--strip-debug --strip-producers --strip-target-features`: ਡੀਬੱਗਿੰਗ ਜਾਣਕਾਰੀ ਅਤੇ ਗੈਰ-ਰਨਟਾਈਮ ਮੈਟਾਡਾਟਾ ਸੈਕਸ਼ਨ ਹਟਾਓ।

ਦੋ ਕਿਸਮਾਂ ਦੇ pass ਚਾਲੂ ਨਹੀਂ ਕੀਤੇ ਜਾ ਸਕਦੇ: `--gto` / `--remove-unused-types` / `--type-merging` ਲਈ `--closed-world` ਧਾਰਨਾ ਦੀ ਲੋੜ ਹੁੰਦੀ ਹੈ, ਜੋ ਹੋਸਟ `imports` ਵਾਲੇ ਲਾਇਬ੍ਰੇਰੀ ਮੋਡੀਊਲਾਂ ਨੂੰ ਖਰਾਬ ਕਰੇਗੀ; `--minify-imports` ਇੰਪੋਰਟ ਨਾਂ ਬਦਲ ਦੇਵੇਗਾ, ਜਿਸ ਨਾਲ `workerd` ਦੇ ਮੋਡੀਊਲ ਅਤੇ ਬਿਲਟ-ਇਨ ਬਾਈਂਡਿੰਗ ਕਨਵੈਨਸ਼ਨ ਖਰਾਬ ਹੋਣਗੇ।

### ਚਰਨ 6: ਰੂਟਿੰਗ, ਟੈਸਟਿੰਗ ਅਤੇ ਡਿਪਲਾਇਮੈਂਟ

#### HTTP ਰੂਟਿੰਗ

| ਵਿਧੀ | ਪਥ | ਵੇਰਵਾ |
| --- | --- | --- |
| `GET` | `/` | ਰਨਟਾਈਮ, wasm exports ਅਤੇ JSPI ਸਪੋਰਟ ਬਾਰੇ ਜਾਣਕਾਰੀ |
| `GET` | `/hello?name=World` | ਸਟਰਿੰਗ ਨੂੰ MoonBit ਵਿੱਚ ਭੇਜ ਕੇ ਸਲਾਮ ਜੋੜਿਆ ਜਾਂਦਾ ਹੈ ਅਤੇ ਨਤੀਜਾ ਵਾਪਸ ਕੀਤਾ ਜਾਂਦਾ ਹੈ |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 ਲੰਬਾਈ, ਕੋਡ ਪੁਆਇੰਟਾਂ ਦੀ ਗਿਣਤੀ, ਪਹਿਲਾ ਅੱਖਰ, ਪਹਿਲੇ 3 ਅੱਖਰ ਅਤੇ ਉਲਟਾਇਆ ਨਤੀਜਾ |
| `POST` | `/echo` | ਰਿਕਵੈਸਟ ਬਾਡੀ ਸਟਰਿੰਗ ਉਲਟਾ ਵਾਪਸ ਕਰੋ (ਗੈਰ-POST ਬੇਨਤੀ ’ਤੇ `405` ਵਾਪਸ ਕਰੋ) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit, JSPI ਰਾਹੀਂ ਅਪਸਟ੍ਰੀਮ `UPSTREAM.fetch` ਕਾਲ ਕਰਦਾ ਹੈ |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit, JSPI ਰਾਹੀਂ `cloudflare:sockets` ਕਾਲ ਕਰਦਾ ਹੈ |
| ਹੋਰ | ਹੋਰ ਪਥ | `404` `{ error: "not_found" }` ਵਾਪਸ ਕਰੋ |

#### ਆਟੋਮੇਟਿਕ ਟੈਸਟਿੰਗ ਅਤੇ ਡਿਪਲਾਇਮੈਂਟ

`./test.js` ਕ੍ਰਮਵਾਰ ਤਿੰਨ ਪੜਾਵਾਂ ਦੀ ਜਾਂਚ ਕਰਦਾ ਹੈ: ਬਿਲਡ ਕਰਕੇ ਆਕਾਰ-ਘਟਾਅ ਦੀ ਪੁਸ਼ਟੀ ਕਰਨੀ, `wasm:js-string` ਦੇ 5 ਐਕਸਪੋਰਟ ਅਤੇ `wasm:js/string-constants` ਦੇ ਕੌਂਸਟੈਂਟਾਂ ਦੀ ਸਟੈਟਿਕ ਜਾਂਚ ਕਰਨੀ, ਅਤੇ `workerd` ਨਾਲ ਸਥਾਨਕ TCP echo ਸਰਵਿਸ ਚਲਾ ਕੇ `lib/cases.js` ਵਿੱਚ ਮੌਜੂਦ ਸਾਰੇ HTTP/JSPI/TCP ਕੇਸ ਚਲਾਉਣਾ।

ਆਨਲਾਈਨ ਡਿਪਲਾਇਮੈਂਟ `./dist.js` ਅਤੇ `lib/cloudflare.js` ਰਾਹੀਂ ਸਿੱਧਾ Cloudflare Workers REST API v4 ਨੂੰ ਕਾਲ ਕਰਕੇ ਪੂਰਾ ਹੁੰਦਾ ਹੈ, `wrangler` ਇੰਸਟਾਲ ਕਰਨ ਦੀ ਲੋੜ ਨਹੀਂ ਹੈ। ਡਿਪਲਾਇਮੈਂਟ ਤੋਂ ਪਹਿਲਾਂ `~/.config/token/cf.js` ਵਿੱਚ (ਜਾਂ `CF_CONFIG` ਰਾਹੀਂ ਨਿਰਧਾਰਤ ਪਾਥ ਵਿੱਚ) `CF_ID` ਅਤੇ `CF_TOKEN` ਐਕਸਪੋਰਟ ਕਰੋ:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers ਸੰਪਾਦਨ ਅਧਿਕਾਰਾਂ ਵਾਲਾ API Token";
```

`./dist.js` ਚਲਾਉਣ ਤੋਂ ਬਾਅਦ, ਸਕ੍ਰਿਪਟ `.wasm` ਨੂੰ ਮੁੜ ਕੰਪਾਈਲ ਅਤੇ ਆਪਟੀਮਾਈਜ਼ ਕਰੇਗੀ, `mooncf-upstream` ਅਤੇ `mooncf-app` ਨੂੰ ਅੱਪਲੋਡ ਕਰ ਕੇ ਉਨ੍ਹਾਂ ਨੂੰ `UPSTREAM` ਨਾਲ ਬੰਧੇਗੀ, ਦੋਵਾਂ ਲਈ `workers.dev` ਸਬਡੋਮੇਨ ਚਾਲੂ ਕਰੇਗੀ, ਅਤੇ ਫਿਰ ਆਨਲਾਈਨ ਪਤਿਆਂ ਉੱਤੇ `onlineCases` ਜਾਂਚ ਚਲਾਏਗੀ।

#### ਆਮ ਕਮਾਂਡ

| ਕਮਾਂਡ | ਵੇਰਵਾ |
| --- | --- |
| `bun install` | ਡਿਪੈਂਡੈਂਸੀਆਂ ਇੰਸਟਾਲ ਕਰੋ (`workerd` ਸਮੇਤ) |
| `./build.js` | `.wasm` ਅਤੇ Brotli ਆਕਾਰ ਨੂੰ ਬਿਲਡ, ਆਪਟੀਮਾਈਜ਼ ਅਤੇ ਆਉਟਪੁੱਟ ਕਰੋ |
| `./test.js` | ਬਿਲਡ, ਸਟੈਟਿਕ imports ਅਤੇ ਲੋਕਲ ਇੰਟੀਗ੍ਰੇਸ਼ਨ ਟੈਸਟ ਚਲਾਓ |
| `./dev.js` | ਲੋਕਲ `workerd` (`127.0.0.1:8787`) ਅਤੇ TCP echo ਸਰਵਿਸ (`127.0.0.1:19999`) ਸ਼ੁਰੂ ਕਰੋ |
| `./dist.js` | Cloudflare ਉੱਤੇ ਪਬਲਿਸ਼ ਕਰੋ ਅਤੇ ਆਨਲਾਈਨ ਜਾਂਚ ਚਲਾਓ |
| `CF_TEST_TCP=1 ./dist.js` | ਪਬਲਿਸ਼ ਕਰੋ ਅਤੇ ਆਨਲਾਈਨ TCP ਜਾਂਚ ਜ਼ਬਰਦਸਤੀ ਚਲਾਓ |

## ਪੰਜ, ਅਗਲੇ ਕਦਮਾਂ ਦੀ ਯੋਜਨਾ

ਮੌਜੂਦਾ ਪ੍ਰੋਜੈਕਟ ਵਿੱਚ `wasm-gc`, JS String Builtins, JSPI ਅਤੇ `cloudflare:sockets` ਦੇ ਸਹਿਯੋਗੀ ਢੰਗ ਦੀ ਪੁਸ਼ਟੀ ਹੋ ਚੁੱਕੀ ਹੈ। ਅੱਗੇ ਇਸ ਆਧਾਰ 'ਤੇ ਸਮਰੱਥਾਵਾਂ ਨੂੰ ਸੁਤੰਤਰ PostgreSQL ਅਤੇ Redis ਕਲਾਇੰਟ ਲਾਇਬ੍ਰੇਰੀਆਂ ਵਿੱਚ ਵਿਸਤਾਰਣ ਦੀ ਯੋਜਨਾ ਹੈ:

1. **ਬਾਈਟ-ਸਟ੍ਰੀਮ ਟ੍ਰਾਂਸਮਿਸ਼ਨ ਲੇਅਰ (`mooncf/socket`)**: ਮੌਜੂਦਾ ਇੱਕ ਵਾਰੀ ਟੈਕਸਟ ਰਿਕਵੈਸਟ ਨੂੰ ਲੰਬੇ ਸਮੇਂ ਵਾਲੇ ਕਨੈਕਸ਼ਨ ਬਾਈਨਰੀ ਬਾਈਟ-ਸਟ੍ਰੀਮ (`Bytes` / `Uint8Array`) ਪੜ੍ਹ-ਲਿਖ ਬ੍ਰਿਜ਼ ਵਿੱਚ ਬਦਲਦਾ ਹੈ, ਜੋ `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` ਅੱਪਗ੍ਰੇਡ ਅਤੇ ਟਾਈਮਆਊਟ ਹੈਂਡਲਿੰਗ ਨੂੰ ਸਮਰਥਨ ਦਿੰਦਾ ਹੈ।
2. **Redis ਕਲਾਇੰਟ (`mooncf/redis`)**: ਸ਼ੁੱਧ MoonBit ਨਾਲ RESP2 / RESP3 ਸਟ੍ਰੀਮਿੰਗ ਪਾਰਸਿੰਗ ਅਤੇ ਐਨਕੋਡਿੰਗ ਲਾਗੂ ਕੀਤੀ ਗਈ ਹੈ, ਜੋ `AUTH` / `HELLO`, ਆਮ KV/Hash/List/ZSet ਕਮਾਂਡ, Pipeline ਅਤੇ `MULTI` / `EXEC` ਨੂੰ ਸਮਰਥਨ ਦਿੰਦਾ ਹੈ।
3. **PostgreSQL ਕਲਾਇੰਟ (`mooncf/pg`)**: ਸ਼ੁੱਧ MoonBit ਨਾਲ Wire Protocol v3 ਲਾਗੂ ਕੀਤੀ ਗਈ ਹੈ, ਜਿਸ ਵਿੱਚ `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 ਪ੍ਰਮਾਣੀਕਰਨ, Simple/Extended Query ਪੈਰਾਮੀਟਰਾਈਜ਼ਡ ਕਵੇਰੀ, ਲੈਣ-ਦੇਣ ਅਤੇ ਆਮ ਟਾਈਪ ਡੀਕੋਡਿੰਗ ਸ਼ਾਮਲ ਹੈ।

## ਛੇ, ਹਵਾਲਾ ਸਮੱਗਰੀ

- [MoonBit ਅਧਿਕਾਰਤ ਬਲੌਗ: JS String Builtins ਸਮਰਥਨ ਦੀ ਸਮਝਾਉਣੀ](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit ਅਧਿਕਾਰਤ ਦਸਤਾਵੇਜ਼](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC ਪ੍ਰਸਤਾਵ ਰਿਪੋਜ਼ਿਟਰੀ](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins ਪ੍ਰਸਤਾਵ](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) ਪ੍ਰਸਤਾਵ](https://github.com/WebAssembly/js-promise-integration)
- [V8 ਅਧਿਕਾਰਤ ਬਲੌਗ: WebAssembly JSPI API ਦਾ ਪਰਿਚਯ](https://v8.dev/blog/jspi)
- [Cloudflare workerd ਓਪਨ-ਸੋਰਸ ਰਿਪੋਜ਼ਿਟਰੀ](https://github.com/cloudflare/workerd)
- [Cloudflare Workers ਦਸਤਾਵੇਜ਼: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers ਦਸਤਾਵੇਜ਼: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf ਆਨਲਾਈਨ ਡੈਮੋ ਪਤਾ](https://mooncf-app.5kk.workers.dev/)
