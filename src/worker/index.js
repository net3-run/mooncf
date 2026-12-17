import { loadExports, wasmMeta } from "./wasm.js";

const STATUS_OK = 200,
  STATUS_NOT_FOUND = 404,
  STATUS_METHOD_NOT_ALLOWED = 405,
  STATUS_SERVER_ERROR = 500,
  DEFAULT_HOST = "127.0.0.1",
  DEFAULT_VALKEY_PORT = 6379,
  DEFAULT_PG_PORT = 5432,
  TLS_OFF = 0,
  TLS_ON = 1,
  TLS_STARTTLS = 2,
  json = (data, status = STATUS_OK) => Response.json(data, { status }),
  envText = (env, name, fallback = "") => {
    const value = env?.[name];
    return value === undefined || value === null || value === "" ? fallback : String(value);
  },
  parseTlsMode = (value, fallback = TLS_OFF) => {
    if (value === undefined || value === null || value === "") return fallback;
    const mode = String(value).trim().toLowerCase();
    if (mode === "on" || mode === "direct" || mode === "true" || mode === "1") return TLS_ON;
    if (mode === "starttls" || mode === "2") return TLS_STARTTLS;
    return TLS_OFF;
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
  errorOf = (text, prefix) => (String(text).startsWith(prefix) ? String(text) : null),
  timed = async (fn) => {
    const started = performance.now(),
      output = await fn();
    return { output, elapsed_ms: Math.round(performance.now() - started) };
  },
  pgConf = (env) => ({
    host: envText(env, "PG_HOST", DEFAULT_HOST),
    port: Number(envText(env, "PG_PORT", DEFAULT_PG_PORT)),
    database: envText(env, "PG_DB", "demo"),
    user: envText(env, "PG_USER", "demo"),
    password: envText(env, "PG_PASS", "local-secret"),
    tls_mode: parseTlsMode(env?.PG_TLS, TLS_OFF),
  }),
  valkeyConf = (env) => ({
    host: envText(env, "VALKEY_HOST", DEFAULT_HOST),
    port: Number(envText(env, "VALKEY_PORT", DEFAULT_VALKEY_PORT)),
    username: envText(env, "VALKEY_USER", ""),
    password: envText(env, "VALKEY_PASS", ""),
    tls_mode: parseTlsMode(env?.VALKEY_TLS, TLS_OFF),
  });

const route = async (request, env, url) => {
  if (url.pathname !== "/") {
    return json({ error: "not_found", path: url.pathname }, STATUS_NOT_FOUND);
  }
  if (request.method !== "GET") {
    return json({ error: "method_not_allowed" }, STATUS_METHOD_NOT_ALLOWED);
  }
  const ex = loadExports(),
    { import_li, export_li } = wasmMeta(),
    pg = pgConf(env),
    vk = valkeyConf(env);
  const [pg_result, vk_result] = await Promise.all([
      timed(() =>
        ex.pgVersion(pg.host, pg.port, pg.database, pg.user, pg.password, pg.tls_mode),
      ),
      timed(() => ex.valkeyVersion(vk.host, vk.port, vk.username, vk.password, vk.tls_mode)),
    ]),
    pg_error = errorOf(pg_result.output, "PG_"),
    vk_error = errorOf(vk_result.output, "VALKEY_ERROR");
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
    databases_ok: !pg_error && !vk_error,
    elapsed_ms: Math.max(pg_result.elapsed_ms, vk_result.elapsed_ms),
  });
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
