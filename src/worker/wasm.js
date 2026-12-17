import WASM_MODULE from "./mooncf.wasm";
import { tcpExchange } from "./tcp.js";

let exports_cache;

const initExports = (env) => {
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
    },
    instance = new WebAssembly.Instance(WASM_MODULE, imports),
    wasm_exports = instance.exports;
  return {
    hello: wasm_exports.hello,
    analyze: wasm_exports.analyze,
    fetchSummary: WebAssembly.promising(wasm_exports.fetch_summary),
    tcpExchange: WebAssembly.promising(wasm_exports.tcp_exchange),
  };
};

export const getExports = (env) => (exports_cache ??= initExports(env)),
  WASM_IMPORTS = WebAssembly.Module.imports(WASM_MODULE),
  WASM_EXPORTS = WebAssembly.Module.exports(WASM_MODULE);
