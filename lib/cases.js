import {
  STATUS_NOT_FOUND,
  assert,
  assertEqual,
  assertIncludes,
  requestJson,
  requestOk,
} from "./check.js";

export const checkRoot = async (base, expect_db = false) => {
    const body = await requestOk(base, "/");
    assertEqual(body.ok, true, "ok");
    assertEqual(body.runtime, "workerd", "runtime");
    assertEqual(body.module_backend, "moonbit-wasm-gc", "module_backend");
    assertEqual(body.jspi, true, "jspi");
    assert(body.postgres && typeof body.postgres === "object", "missing postgres info");
    assert(body.valkey && typeof body.valkey === "object", "missing valkey info");
    if (expect_db) {
      assertEqual(body.databases_ok, true, "databases_ok");
      assertIncludes(body.postgres.version, "PostgreSQL", "postgres version");
      assert(body.valkey.version.length > 0, "empty valkey version");
    }
    return body;
  },
  checkNotFound = async (base) => {
    const { response, body } = await requestJson(base, "/missing");
    assertEqual(response.status, STATUS_NOT_FOUND, "status");
    assertEqual(body.error, "not_found", "error");
    return body;
  },
  localCases = (base) => [
    ["http-root", () => checkRoot(base)],
    ["http-not-found", () => checkNotFound(base)],
  ],
  onlineCases = (base, env = {}) => [
    [
      "online-root",
      () => checkRoot(base, Boolean(env.PG_HOST && env.VALKEY_HOST)),
    ],
  ];
