import {
  STATUS_METHOD_NOT_ALLOWED,
  STATUS_NOT_FOUND,
  assert,
  assertEqual,
  assertIncludes,
  requestJson,
  requestOk,
} from "./check.js";

const REQUIRED_EXPORT_LI = ["hello", "analyze", "fetch_summary", "tcp_exchange"];

export const checkRoot = async (base, expect_db = false) => {
    const body = await requestOk(base, "/");
    assertEqual(body.ok, true, "ok");
    assertEqual(body.runtime, "workerd", "runtime");
    assertEqual(body.module_backend, "moonbit-wasm-gc", "module_backend");
    assertEqual(body.jspi, true, "jspi");
    for (const name of REQUIRED_EXPORT_LI) {
      assert(body.wasm_exports.includes(name), "missing " + name + " export");
    }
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
  checkLegacyGone = async (base) => {
    for (const path of ["/hello", "/pg", "/valkey", "/cache", "/db-version"]) {
      const { response } = await requestJson(base, path);
      assertEqual(response.status, STATUS_NOT_FOUND, path + " status");
    }
    const { response } = await requestJson(base, "/", { method: "POST" });
    assertEqual(response.status, STATUS_METHOD_NOT_ALLOWED, "POST / status");
    return { removed: 5 };
  },
  localCases = (base) => [
    ["http-root", () => checkRoot(base)],
    ["http-not-found", () => checkNotFound(base)],
    ["legacy-routes-removed", () => checkLegacyGone(base)],
  ],
  onlineCases = (base, env = {}) => [
    [
      "online-root",
      () => checkRoot(base, Boolean(env.PG_HOST && env.VALKEY_HOST)),
    ],
  ];
