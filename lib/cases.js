import {
  STATUS_METHOD_NOT_ALLOWED,
  STATUS_NOT_FOUND,
  assert,
  assertEqual,
  assertIncludes,
  requestJson,
  requestOk,
  toQuery,
} from "./check.js";

const REQUIRED_EXPORT_LI = ["hello", "analyze", "fetch_summary", "tcp_exchange"],
  DEFAULT_TCP_PORT = 19999,
  HTTP_PORT = 80,
  FETCH_DELTA_MS = 50;

export const checkRoot = async (base) => {
    const body = await requestOk(base, "/");
    assertEqual(body.ok, true, "ok");
    assertEqual(body.runtime, "workerd", "runtime");
    assertEqual(body.module_backend, "moonbit-wasm-gc", "module_backend");
    assertEqual(body.jspi, true, "jspi");
    for (const name of REQUIRED_EXPORT_LI) {
      assert(body.wasm_exports.includes(name), "missing " + name + " export");
    }
    return body;
  },
  checkHello = async (base, name = "MoonBit 你好 🚀") => {
    const body = await requestOk(base, "/hello?" + toQuery([["name", name]]));
    assertEqual(body.input, name, "input");
    assertEqual(body.output, "Hello, " + name + "! 👋", "output");
    return body;
  },
  checkEcho = async (base, payload = "line1\n你好 👋") => {
    const body = await requestOk(base, "/echo", {
      method: "POST",
      body: payload,
    });
    assertEqual(body, "Hello, " + payload + "! 👋", "body");
    return body;
  },
  checkAnalyze = async (base, input, expected) => {
    const body = await requestOk(base, "/analyze?" + toQuery([["text", input]]));
    assertEqual(body.input, input, "input");
    assertEqual(body.output, expected, "output");
    return body;
  },
  checkAnalyzeEmpty = async (base) => {
    const body = await requestOk(base, "/analyze?text=");
    assertEqual(
      body.output,
      "code_units=0|code_points=0|first=<empty>|prefix=|reversed=",
      "output",
    );
    return body;
  },
  checkFetch = async (
    base,
    ms = 300,
    text = "upstream 异步响应 ✅",
    min_elapsed = Math.max(ms - FETCH_DELTA_MS, 0),
  ) => {
    const target = "/delay?" + toQuery([["ms", ms], ["text", text]]),
      body = await requestOk(base, "/fetch?" + toQuery([["path", target]]));
    assertEqual(
      body.output,
      "moonbit-fetched(" + text + ") size=" + text.length,
      "output",
    );
    assert(
      body.elapsed_ms >= min_elapsed,
      "expected async wait >= " + min_elapsed + "ms, got " + body.elapsed_ms,
    );
    return body;
  },
  checkTcp = async (
    base,
    {
      host = "127.0.0.1",
      port = DEFAULT_TCP_PORT,
      message = "hello tcp",
      expected = "moonbit-tcp(echo:" + message + ") size=" + ("echo:" + message).length,
    } = {},
  ) => {
    const query = toQuery([
        ["host", host],
        ["port", port],
        ["message", message],
      ]),
      body = await requestOk(base, "/tcp?" + query);
    assertEqual(body.host, host, "host");
    assertEqual(body.port, port, "port");
    assertEqual(body.message, message, "message");
    assertEqual(body.output, expected, "output");
    return body;
  },
  checkTcpHttp = async (base) => {
    const payload = "GET / HTTP/1.0\r\nHost: example.com\r\n\r\n",
      query = toQuery([
        ["host", "example.com"],
        ["port", HTTP_PORT],
        ["message", payload],
      ]),
      body = await requestOk(base, "/tcp?" + query);
    assert(body.output.startsWith("moonbit-tcp(HTTP/"), "expected HTTP response, got " + body.output);
    assert(body.output.includes("200 OK"), "expected 200 OK, got " + body.output);
    return body;
  },
  checkNotFound = async (base) => {
    const { response, body } = await requestJson(base, "/missing");
    assertEqual(response.status, STATUS_NOT_FOUND, "status");
    assertEqual(body.error, "not_found", "error");
    return body;
  },
  checkMethodNotAllowed = async (base) => {
    const { response, body } = await requestJson(base, "/echo");
    assertEqual(response.status, STATUS_METHOD_NOT_ALLOWED, "status");
    assertEqual(body.error, "method_not_allowed", "error");
    return body;
  },
  localCases = (base) => [
    ["http-root", () => checkRoot(base)],
    ["http-hello-unicode-string", () => checkHello(base)],
    ["http-echo-post-body", () => checkEcho(base)],
    [
      "string-analyze-builtins",
      () =>
        checkAnalyze(
          base,
          "Hello 世界 👋",
          "code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH",
        ),
    ],
    ["string-analyze-empty", () => checkAnalyzeEmpty(base)],
    ["async-fetch-jspi", () => checkFetch(base)],
    ["tcp-connect-local", () => checkTcp(base)],
    ["http-not-found", () => checkNotFound(base)],
    ["http-method-not-allowed", () => checkMethodNotAllowed(base)],
  ],
  checkOnlinePg = async (base) => {
    const body = await requestOk(base, "/pg");
    for (const part of [
      "row=你好",
      "n=42",
      "flag=true",
      "data_len=2",
      "data=00ff",
      "empty=true",
      "score=3.5",
      "inserted=1",
      "after_rollback=0",
      "after_commit=2",
      "server_version=",
    ]) {
      assertIncludes(body.output, part, "online pg");
    }
    return {
      host: body.host,
      port: body.port,
      tls_mode: body.tls_mode,
      elapsed_ms: body.elapsed_ms,
    };
  },
  checkOnlineValkey = async (base) => {
    const ping = await requestOk(base, "/valkey-ping");
    assertEqual(ping.output, "PONG", "output");
    const key = "mooncf:online:kv:" + Date.now(),
      kv = await requestOk(base, "/valkey?" + toQuery([["key", key]]));
    for (const part of ["get=hello 你好", "incr=1", "incrby=42", "setnx=false", "del=true"]) {
      assertIncludes(kv.output, part, "online valkey");
    }
    return {
      host: ping.host,
      port: ping.port,
      ping: ping.output,
      elapsed_ms: ping.elapsed_ms,
    };
  },
  checkOnlineDbVersion = async (base) => {
    const body = await requestOk(base, "/db-version");
    assertEqual(body.ok, true, "db version ok");
    assertIncludes(body.postgres.version, "PostgreSQL", "postgres version");
    assertIncludes(body.valkey.version, "", "valkey version");
    assert(body.valkey.version.length > 0, "empty valkey version");
    return {
      postgres: body.postgres.version,
      valkey: body.valkey.version,
      elapsed_ms: body.elapsed_ms,
    };
  },
  checkOnlineCache = async (base) => {
    const key = "mooncf:online:cache:" + Date.now(),
      query = toQuery([["key", key]]),
      first = await requestOk(base, "/cache?" + query);
    assertIncludes(first.output, "hit=false", "online cache first");
    assertIncludes(first.output, "source=pg", "online cache first");
    assertIncludes(first.output, "value=pg:" + key, "online cache first");
    const second = await requestOk(base, "/cache?" + query);
    assertIncludes(second.output, "hit=true", "online cache second");
    assertIncludes(second.output, "source=valkey", "online cache second");
    return { key, first: first.output, second: second.output };
  },
  onlineCases = (base, env = {}) => [
    ["online-root", () => checkRoot(base)],
    ["online-hello", () => checkHello(base, "MoonBit 线上 🚀")],
    ["online-fetch", () => checkFetch(base, 200, "online 异步 ✅")],
    ["online-echo", () => checkEcho(base, "线上 POST 体 👋")],
    ...(env.PG_HOST ? [["online-pg", () => checkOnlinePg(base)]] : []),
    ...(env.VALKEY_HOST ? [["online-valkey", () => checkOnlineValkey(base)]] : []),
    ...(env.PG_HOST && env.VALKEY_HOST
      ? [["online-cache", () => checkOnlineCache(base)]]
      : []),
    ...(env.PG_HOST && env.VALKEY_HOST
      ? [["online-db-version", () => checkOnlineDbVersion(base)]]
      : []),
  ];
