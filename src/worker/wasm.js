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

let exports_cache;

const initExports = (env) => {
  const imports = {
      env: {
        fetch: new WebAssembly.Suspending(async (path) => {
          const response = await env.UPSTREAM.fetch(new Request("http://upstream" + path));
          return await response.text();
        }),
        socket_connect: new WebAssembly.Suspending(socketConnect),
        socket_write: new WebAssembly.Suspending(socketWrite),
        socket_read: new WebAssembly.Suspending(socketRead),
        socket_start_tls: new WebAssembly.Suspending(socketStartTls),
        socket_close: socketClose,
        socket_set_timeout: socketSetTimeout,
        socket_error: socketError,
        crypto_random: cryptoRandom,
        crypto_sha256: new WebAssembly.Suspending(cryptoSha256),
        crypto_hmac_sha256: new WebAssembly.Suspending(cryptoHmacSha256),
        crypto_pbkdf2_sha256: new WebAssembly.Suspending(cryptoPbkdf2Sha256),
        crypto_normalize: cryptoNormalize,
      },
    },
    instance = new WebAssembly.Instance(WASM_MODULE, imports),
    wasm_exports = instance.exports;
  return {
    hello: wasm_exports.hello,
    analyze: wasm_exports.analyze,
    fetchSummary: WebAssembly.promising(wasm_exports.fetch_summary),
    tcpExchange: WebAssembly.promising(wasm_exports.tcp_exchange),
    valkeyPing: WebAssembly.promising(wasm_exports.valkey_ping),
    valkeyKvDemo: WebAssembly.promising(wasm_exports.valkey_kv_demo),
    valkeyCollectionsDemo: WebAssembly.promising(wasm_exports.valkey_collections_demo),
    valkeyPipelineDemo: WebAssembly.promising(wasm_exports.valkey_pipeline_demo),
    pgDemo: WebAssembly.promising(wasm_exports.pg_demo),
    cacheDemo: WebAssembly.promising(wasm_exports.cache_demo),
  };
};

export const getExports = (env) => (exports_cache ??= initExports(env)),
  WASM_IMPORTS = WebAssembly.Module.imports(WASM_MODULE),
  WASM_EXPORTS = WebAssembly.Module.exports(WASM_MODULE);
