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

const initExports = () => {
  const imports = {
      env: {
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
    pgVersion: promising(wasm_exports.pg_version),
    valkeyVersion: promising(wasm_exports.valkey_version),
  };
};

export const loadExports = () => {
    if (!exports_cache) exports_cache = initExports();
    return exports_cache;
  },
  wasmMeta = () => {
    if (!meta_cache) {
      meta_cache = {
        import_li: WebAssembly.Module.imports(WASM_MODULE),
        export_li: WebAssembly.Module.exports(WASM_MODULE),
      };
    }
    return meta_cache;
  };
