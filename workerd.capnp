using Workerd = import "/workerd/workerd.capnp";

const config :Workerd.Config = (
  services = [
    ( name = "internet",
      network = (
        allow = ["public", "private", "local"],
      )
    ),
    ( name = "app",
      worker = (
        modules = [
          (name = "index.js", esModule = embed "src/worker/index.js"),
          (name = "wasm.js", esModule = embed "src/worker/wasm.js"),
          (name = "tcp.js", esModule = embed "src/worker/tcp.js"),
          (name = "bytes.js", esModule = embed "src/worker/bytes.js"),
          (name = "socket.js", esModule = embed "src/worker/socket.js"),
          (name = "crypto.js", esModule = embed "src/worker/crypto.js"),
          (name = "mooncf.wasm", wasm = embed "_build/mooncf.wasm")
        ],
        bindings = [
          ( name = "UPSTREAM", service = "upstream" )
        ],
        compatibilityDate = "2026-12-01",
        compatibilityFlags = ["wasm_esm_integration_builtins"],
      )
    ),
    ( name = "upstream",
      worker = (
        modules = [
          (name = "upstream.js", esModule = embed "src/worker/upstream.js")
        ],
        compatibilityDate = "2026-12-01",
      )
    ),
  ],
  sockets = [
    ( name = "http",
      address = "127.0.0.1:8787",
      http = (),
      service = "app",
    ),
  ],
);
