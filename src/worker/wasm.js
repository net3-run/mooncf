import WASM_MODULE from "./mooncf.wasm";
import {
  cryptoHmacSha256,
  cryptoNormalize,
  cryptoPbkdf2Sha256,
  cryptoRandom,
  cryptoSha256,
} from "./crypto.js";
import {
  socketClose,
  socketConnect,
  socketError,
  socketRead,
  socketSetTimeout,
  socketStartTls,
  socketWrite,
} from "./socket.js";

const suspending = (fn) => new WebAssembly.Suspending(fn),
  promising = (fn) => WebAssembly.promising(fn);

let exports_cache, meta_cache;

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
    valkeyPing: promising(wasm_exports.valkey_ping),
    valkeyKvDemo: promising(wasm_exports.valkey_kv_demo),
    valkeyCollectionsDemo: promising(wasm_exports.valkey_collections_demo),
    valkeyPipelineDemo: promising(wasm_exports.valkey_pipeline_demo),
    pgDemo: promising(wasm_exports.pg_demo),
    pgVersion: promising(wasm_exports.pg_version),
    valkeyVersion: promising(wasm_exports.valkey_version),
    cacheDemo: promising(wasm_exports.cache_demo),
  };
};

export const loadExports = (env) => (exports_cache ??= initExports(env)),
  wasmMeta = () =>
    (meta_cache ??= {
      import_li: WebAssembly.Module.imports(WASM_MODULE),
      export_li: WebAssembly.Module.exports(WASM_MODULE),
    });
