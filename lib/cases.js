import { assert, assertEqual, requestJson } from "./check.js";

const requestOk = async (base, path, init) => {
  const { response, body } = await requestJson(base, path, init);
  assertEqual(response.status, 200, "status");
  return body;
};

export const checkRoot = async (base) => {
  const body = await requestOk(base, "/");
  assertEqual(body.ok, true, "ok");
  assertEqual(body.runtime, "workerd", "runtime");
  assertEqual(body.module_backend, "moonbit-wasm-gc", "module_backend");
  assertEqual(body.jspi, true, "jspi");
  assert(body.wasm_exports.includes("hello"), "missing hello export");
  assert(body.wasm_exports.includes("analyze"), "missing analyze export");
  assert(body.wasm_exports.includes("fetch_summary"), "missing fetch_summary export");
  assert(body.wasm_exports.includes("tcp_exchange"), "missing tcp_exchange export");
  return body;
};

export const checkHello = async (base, name = "MoonBit 你好 🚀") => {
  const body = await requestOk(base, "/hello?name=" + encodeURIComponent(name));
  assertEqual(body.input, name, "input");
  assertEqual(body.output, "Hello, " + name + "! 👋", "output");
  return body;
};

export const checkEcho = async (base, payload = "line1\n你好 👋") => {
  const body = await requestOk(base, "/echo", {
    method: "POST",
    body: payload,
  });
  assertEqual(body, "Hello, " + payload + "! 👋", "body");
  return body;
};

export const checkAnalyze = async (base, input, expected) => {
  const body = await requestOk(base, "/analyze?text=" + encodeURIComponent(input));
  assertEqual(body.input, input, "input");
  assertEqual(body.output, expected, "output");
  return body;
};

export const checkAnalyzeEmpty = async (base) => {
  const body = await requestOk(base, "/analyze?text=");
  assertEqual(
    body.output,
    "code_units=0|code_points=0|first=<empty>|prefix=|reversed=",
    "output",
  );
  return body;
};

export const checkFetch = async (
  base,
  ms = 300,
  text = "upstream 异步响应 ✅",
  min_elapsed = Math.max(ms - 50, 0),
) => {
  const target = "/delay?ms=" + ms + "&text=" + encodeURIComponent(text),
    body = await requestOk(base, "/fetch?path=" + encodeURIComponent(target));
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
};

export const checkTcp = async (
  base,
  {
    host = "127.0.0.1",
    port = 19999,
    message = "hello tcp",
    expected = "moonbit-tcp(echo:" + message + ") size=" + ("echo:" + message).length,
  } = {},
) => {
  const body = await requestOk(
    base,
    "/tcp?host=" +
      encodeURIComponent(host) +
      "&port=" +
      port +
      "&message=" +
      encodeURIComponent(message),
  );
  assertEqual(body.host, host, "host");
  assertEqual(body.port, port, "port");
  assertEqual(body.message, message, "message");
  assertEqual(body.output, expected, "output");
  return body;
};

export const checkTcpHttp = async (base) => {
  const payload = "GET / HTTP/1.0\r\nHost: example.com\r\n\r\n",
    body = await requestOk(
      base,
      "/tcp?host=example.com&port=80&message=" + encodeURIComponent(payload),
    );
  assert(body.output.startsWith("moonbit-tcp(HTTP/"), "expected HTTP response, got " + body.output);
  assert(body.output.includes("200 OK"), "expected 200 OK, got " + body.output);
  return body;
};

export const checkNotFound = async (base) => {
  const { response, body } = await requestJson(base, "/missing");
  assertEqual(response.status, 404, "status");
  assertEqual(body.error, "not_found", "error");
  return body;
};

export const checkMethodNotAllowed = async (base) => {
  const { response, body } = await requestJson(base, "/echo");
  assertEqual(response.status, 405, "status");
  assertEqual(body.error, "method_not_allowed", "error");
  return body;
};

export const localCases = (base) => [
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
];

export const onlineCases = (base) => [
  ["online-root", () => checkRoot(base)],
  ["online-hello", () => checkHello(base, "MoonBit 线上 🚀")],
  ["online-fetch", () => checkFetch(base, 200, "online 异步 ✅")],
  ["online-echo", () => checkEcho(base, "线上 POST 体 👋")],
];
