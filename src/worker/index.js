import { WASM_EXPORTS, WASM_IMPORTS, getExports } from "./wasm.js";

const json = (data, status = 200) => Response.json(data, { status }),
  text = (body, status = 200) =>
    new Response(body, {
      status,
      headers: { "content-type": "text/plain; charset=utf-8" },
    });

const timed = async (fn) => {
  const started = performance.now(),
    output = await fn();
  return { output, elapsed_ms: Math.round(performance.now() - started) };
};

const route = async (request, env, url) => {
  const ex = getExports(env);
  switch (url.pathname) {
    case "/":
      return json({
        ok: true,
        runtime: "workerd",
        module_backend: "moonbit-wasm-gc",
        wasm_import_modules: [...new Set(WASM_IMPORTS.map((item) => item.module))],
        wasm_exports: WASM_EXPORTS.map((item) => item.name),
        string_constant_namespace: "wasm:js/string-constants",
        jspi:
          typeof WebAssembly.Suspending === "function" &&
          typeof WebAssembly.promising === "function",
      });
    case "/hello": {
      const name = url.searchParams.get("name") ?? "World";
      return json({ input: name, output: ex.hello(name) });
    }
    case "/analyze": {
      const input = url.searchParams.get("text") ?? "Hello 世界 👋";
      return json({ input, output: ex.analyze(input) });
    }
    case "/echo": {
      if (request.method !== "POST") {
        return json({ error: "method_not_allowed" }, 405);
      }
      const body = await request.text();
      return text(ex.hello(body));
    }
    case "/fetch": {
      const target =
        url.searchParams.get("path") ??
        "/delay?ms=250&text=" + encodeURIComponent("upstream 异步响应 ✅");
      const { output, elapsed_ms } = await timed(() => ex.fetchSummary(target));
      return json({ target, output, elapsed_ms });
    }
    case "/tcp": {
      const host = url.searchParams.get("host") ?? "127.0.0.1",
        port = Number(url.searchParams.get("port") ?? 19999),
        message = url.searchParams.get("message") ?? "hello tcp";
      const { output, elapsed_ms } = await timed(() => ex.tcpExchange(host, port, message));
      return json({ host, port, message, output, elapsed_ms });
    }
    case "/valkey-ping": {
      const host = url.searchParams.get("host") ?? "127.0.0.1",
        port = Number(url.searchParams.get("port") ?? 6379),
        timeout_ms = Number(url.searchParams.get("timeout_ms") ?? 3000);
      const { output, elapsed_ms } = await timed(() => ex.valkeyPing(host, port, timeout_ms));
      return json({ host, port, output, elapsed_ms });
    }
    case "/valkey-kv": {
      const host = url.searchParams.get("host") ?? "127.0.0.1",
        port = Number(url.searchParams.get("port") ?? 6379),
        key = url.searchParams.get("key") ?? "mooncf:demo";
      const { output, elapsed_ms } = await timed(() => ex.valkeyKvDemo(host, port, key));
      return json({ host, port, key, output, elapsed_ms });
    }
    case "/valkey-collections": {
      const host = url.searchParams.get("host") ?? "127.0.0.1",
        port = Number(url.searchParams.get("port") ?? 6379),
        key = url.searchParams.get("key") ?? "mooncf:coll";
      const { output, elapsed_ms } = await timed(() =>
        ex.valkeyCollectionsDemo(host, port, key),
      );
      return json({ host, port, key, output, elapsed_ms });
    }
    case "/valkey-pipeline": {
      const host = url.searchParams.get("host") ?? "127.0.0.1",
        port = Number(url.searchParams.get("port") ?? 6379),
        key = url.searchParams.get("key") ?? "mooncf:pipe";
      const { output, elapsed_ms } = await timed(() =>
        ex.valkeyPipelineDemo(host, port, key),
      );
      return json({ host, port, key, output, elapsed_ms });
    }
    case "/pg": {
      const host = url.searchParams.get("host") ?? "127.0.0.1",
        port = Number(url.searchParams.get("port") ?? 5432),
        database = url.searchParams.get("database") ?? "demo",
        user = url.searchParams.get("user") ?? "demo",
        password = url.searchParams.get("password") ?? "local-secret",
        tls_mode = Number(url.searchParams.get("tls") ?? 0);
      const { output, elapsed_ms } = await timed(() =>
        ex.pgDemo(host, port, database, user, password, tls_mode),
      );
      return json({ host, port, database, tls_mode, output, elapsed_ms });
    }
    case "/valkey": {
      const host = url.searchParams.get("host") ?? "127.0.0.1",
        port = Number(url.searchParams.get("port") ?? 6379),
        key = url.searchParams.get("key") ?? "mooncf:demo";
      const { output, elapsed_ms } = await timed(() => ex.valkeyKvDemo(host, port, key));
      return json({ host, port, key, output, elapsed_ms });
    }
    case "/cache": {
      const redis_host = url.searchParams.get("redis_host") ?? url.searchParams.get("host") ?? "127.0.0.1",
        redis_port = Number(url.searchParams.get("redis_port") ?? url.searchParams.get("port") ?? 6379),
        pg_host = url.searchParams.get("pg_host") ?? "127.0.0.1",
        pg_port = Number(url.searchParams.get("pg_port") ?? 5432),
        database = url.searchParams.get("database") ?? "demo",
        user = url.searchParams.get("user") ?? "demo",
        password = url.searchParams.get("password") ?? "local-secret",
        tls_mode = Number(url.searchParams.get("tls") ?? 0),
        key = url.searchParams.get("key") ?? "mooncf:cache";
      const { output, elapsed_ms } = await timed(() =>
        ex.cacheDemo(
          redis_host,
          redis_port,
          pg_host,
          pg_port,
          database,
          user,
          password,
          tls_mode,
          key,
        ),
      );
      return json({ key, output, elapsed_ms });
    }
    default:
      return json({ error: "not_found", path: url.pathname }, 404);
  }
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    try {
      return await route(request, env, url);
    } catch (error) {
      return json({ error: String(error?.stack ?? error) }, 500);
    }
  },
};
