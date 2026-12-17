import { loadExports, wasmMeta } from "./wasm.js";

const STATUS_OK = 200,
  STATUS_NOT_FOUND = 404,
  STATUS_METHOD_NOT_ALLOWED = 405,
  STATUS_SERVER_ERROR = 500,
  DEFAULT_HOST = "127.0.0.1",
  DEFAULT_VALKEY_PORT = 6379,
  DEFAULT_PG_PORT = 5432,
  DEFAULT_TCP_PORT = 19999,
  DEFAULT_FETCH_MS = 250,
  DEFAULT_TIMEOUT_MS = 3000,
  TLS_OFF = 0,
  TLS_STARTTLS = 1,
  TLS_ON = 2,
  json = (data, status = STATUS_OK) => Response.json(data, { status }),
  text = (body, status = STATUS_OK) =>
    new Response(body, {
      status,
      headers: { "content-type": "text/plain; charset=utf-8" },
    }),
  envText = (env, name, fallback = "") => {
    const value = env?.[name];
    return value === undefined || value === null || value === "" ? fallback : String(value);
  },
  parseTlsMode = (value, fallback = TLS_OFF) => {
    if (value === undefined || value === null || value === "") return fallback;
    const mode = String(value).trim().toLowerCase();
    if (mode === "on" || mode === "direct" || mode === "true" || mode === "2") return TLS_ON;
    if (mode === "starttls" || mode === "1") return TLS_STARTTLS;
    return TLS_OFF;
  },
  paramStr = (params, name, fallback) => params.get(name) ?? fallback,
  paramInt = (params, name, fallback) => Number(params.get(name) ?? fallback),
  paramTls = (params, name, fallback) =>
    params.has(name) ? parseTlsMode(params.get(name), fallback) : fallback,
  valkeyParams = (params, env, host_key = "host", port_key = "port") => ({
    host: paramStr(params, host_key, envText(env, "VALKEY_HOST", DEFAULT_HOST)),
    port: paramInt(params, port_key, envText(env, "VALKEY_PORT", DEFAULT_VALKEY_PORT)),
    username: paramStr(params, "username", envText(env, "VALKEY_USER", "")),
    password: paramStr(params, "password", envText(env, "VALKEY_PASS", "")),
    tls_mode: paramTls(params, "tls", parseTlsMode(env?.VALKEY_TLS, TLS_OFF)),
  }),
  pgParams = (params, env, host_key = "host", port_key = "port") => ({
    host: paramStr(params, host_key, envText(env, "PG_HOST", DEFAULT_HOST)),
    port: paramInt(params, port_key, envText(env, "PG_PORT", DEFAULT_PG_PORT)),
    database: paramStr(params, "database", envText(env, "PG_DB", "demo")),
    user: paramStr(params, "user", envText(env, "PG_USER", "demo")),
    password: paramStr(params, "password", envText(env, "PG_PASS", "local-secret")),
    tls_mode: paramTls(params, "tls", parseTlsMode(env?.PG_TLS, TLS_OFF)),
  }),
  timed = async (fn) => {
    const started = performance.now(),
      output = await fn();
    return { output, elapsed_ms: Math.round(performance.now() - started) };
  },
  infoField = (text, names) => {
    for (const line of String(text).split(/\r?\n/)) {
      const sep = line.indexOf(":");
      if (sep <= 0) continue;
      const key = line.slice(0, sep);
      if (names.includes(key)) return line.slice(sep + 1).trim();
    }
    return "";
  },
  outputError = (text, prefix) => (String(text).startsWith(prefix) ? String(text) : null),
  valkeyRun = async (params, env, fn, default_key) => {
    const vk = valkeyParams(params, env),
      key = paramStr(params, "key", default_key),
      { output, elapsed_ms } = await timed(() =>
        fn(vk.host, vk.port, key, vk.username, vk.password, vk.tls_mode),
      );
    return json({
      host: vk.host,
      port: vk.port,
      tls_mode: vk.tls_mode,
      key,
      output,
      elapsed_ms,
    });
  };

const route = async (request, env, url) => {
  const ex = loadExports(env),
    params = url.searchParams;
  switch (url.pathname) {
    case "/": {
      const { import_li, export_li } = wasmMeta();
      return json({
        ok: true,
        runtime: "workerd",
        module_backend: "moonbit-wasm-gc",
        wasm_import_modules: [...new Set(import_li.map((item) => item.module))],
        wasm_exports: export_li.map((item) => item.name),
        string_constant_namespace: "wasm:js/string-constants",
        jspi:
          typeof WebAssembly.Suspending === "function" &&
          typeof WebAssembly.promising === "function",
      });
    }
    case "/hello": {
      const name = paramStr(params, "name", "World");
      return json({ input: name, output: ex.hello(name) });
    }
    case "/analyze": {
      const input = paramStr(params, "text", "Hello 世界 👋");
      return json({ input, output: ex.analyze(input) });
    }
    case "/echo": {
      if (request.method !== "POST") {
        return json({ error: "method_not_allowed" }, STATUS_METHOD_NOT_ALLOWED);
      }
      return text(ex.hello(await request.text()));
    }
    case "/fetch": {
      const target = paramStr(
          params,
          "path",
          "/delay?ms=" + DEFAULT_FETCH_MS + "&text=" + encodeURIComponent("upstream 异步响应 ✅"),
        ),
        { output, elapsed_ms } = await timed(() => ex.fetchSummary(target));
      return json({ target, output, elapsed_ms });
    }
    case "/tcp": {
      const host = paramStr(params, "host", DEFAULT_HOST),
        port = paramInt(params, "port", DEFAULT_TCP_PORT),
        message = paramStr(params, "message", "hello tcp"),
        { output, elapsed_ms } = await timed(() => ex.tcpExchange(host, port, message));
      return json({ host, port, message, output, elapsed_ms });
    }
    case "/valkey-ping": {
      const vk = valkeyParams(params, env),
        timeout_ms = paramInt(params, "timeout_ms", DEFAULT_TIMEOUT_MS),
        { output, elapsed_ms } = await timed(() =>
          ex.valkeyPing(vk.host, vk.port, timeout_ms, vk.username, vk.password, vk.tls_mode),
        );
      return json({
        host: vk.host,
        port: vk.port,
        tls_mode: vk.tls_mode,
        output,
        elapsed_ms,
      });
    }
    case "/valkey":
    case "/valkey-kv":
      return await valkeyRun(params, env, ex.valkeyKvDemo, "mooncf:demo");
    case "/valkey-collections":
      return await valkeyRun(params, env, ex.valkeyCollectionsDemo, "mooncf:coll");
    case "/valkey-pipeline":
      return await valkeyRun(params, env, ex.valkeyPipelineDemo, "mooncf:pipe");
    case "/pg": {
      const pg = pgParams(params, env),
        { output, elapsed_ms } = await timed(() =>
          ex.pgDemo(pg.host, pg.port, pg.database, pg.user, pg.password, pg.tls_mode),
        );
      return json({
        host: pg.host,
        port: pg.port,
        database: pg.database,
        tls_mode: pg.tls_mode,
        output,
        elapsed_ms,
      });
    }
    case "/pg-version": {
      const pg = pgParams(params, env),
        { output, elapsed_ms } = await timed(() =>
          ex.pgVersion(pg.host, pg.port, pg.database, pg.user, pg.password, pg.tls_mode),
        ),
        error = outputError(output, "PG_");
      return json({
        ok: !error,
        host: pg.host,
        port: pg.port,
        database: pg.database,
        tls_mode: pg.tls_mode,
        version: error ? "" : output,
        error,
        elapsed_ms,
      });
    }
    case "/valkey-version": {
      const vk = valkeyParams(params, env),
        { output, elapsed_ms } = await timed(() =>
          ex.valkeyVersion(vk.host, vk.port, vk.username, vk.password, vk.tls_mode),
        ),
        error = outputError(output, "VALKEY_ERROR");
      return json({
        ok: !error,
        host: vk.host,
        port: vk.port,
        tls_mode: vk.tls_mode,
        version: error ? "" : infoField(output, ["valkey_version", "redis_version"]),
        mode: error ? "" : infoField(output, ["redis_mode", "server_mode", "mode"]),
        error,
        elapsed_ms,
      });
    }
    case "/db-version": {
      const pg = pgParams(params, env),
        vk = valkeyParams(params, env);
      const [pg_result, vk_result] = await Promise.all([
        timed(() => ex.pgVersion(pg.host, pg.port, pg.database, pg.user, pg.password, pg.tls_mode)),
        timed(() => ex.valkeyVersion(vk.host, vk.port, vk.username, vk.password, vk.tls_mode)),
      ]);
      const pg_error = outputError(pg_result.output, "PG_"),
        vk_error = outputError(vk_result.output, "VALKEY_ERROR");
      return json({
        ok: !pg_error && !vk_error,
        postgres: {
          host: pg.host,
          port: pg.port,
          database: pg.database,
          tls_mode: pg.tls_mode,
          version: pg_error ? "" : pg_result.output,
          error: pg_error,
          elapsed_ms: pg_result.elapsed_ms,
        },
        valkey: {
          host: vk.host,
          port: vk.port,
          tls_mode: vk.tls_mode,
          version: vk_error
            ? ""
            : infoField(vk_result.output, ["valkey_version", "redis_version"]),
          mode: vk_error
            ? ""
            : infoField(vk_result.output, ["redis_mode", "server_mode", "mode"]),
          error: vk_error,
          elapsed_ms: vk_result.elapsed_ms,
        },
        elapsed_ms: Math.max(pg_result.elapsed_ms, vk_result.elapsed_ms),
      });
    }
    case "/cache": {
      const vk = valkeyParams(params, env, "redis_host", "redis_port"),
        pg = pgParams(params, env, "pg_host", "pg_port"),
        key = paramStr(params, "key", "mooncf:cache"),
        { output, elapsed_ms } = await timed(() =>
          ex.cacheDemo(
            vk.host,
            vk.port,
            vk.username,
            vk.password,
            vk.tls_mode,
            pg.host,
            pg.port,
            pg.database,
            pg.user,
            pg.password,
            pg.tls_mode,
            key,
          ),
        );
      return json({ key, output, elapsed_ms });
    }
    default:
      return json({ error: "not_found", path: url.pathname }, STATUS_NOT_FOUND);
  }
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    try {
      return await route(request, env, url);
    } catch (error) {
      return json({ error: String(error?.stack ?? error) }, STATUS_SERVER_ERROR);
    }
  },
};
