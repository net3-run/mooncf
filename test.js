#!/usr/bin/env -S bun
import { buildWasm, OPTIMIZED_WASM } from "./lib/build.js";
import { localCases } from "./lib/cases.js";
import { assert, errorMessage } from "./lib/check.js";
import { startTcpEchoServer } from "./lib/tcp-server.js";
import { inspectWasm } from "./lib/wasm.js";
import { canConnect, capture, withWorkerd, workerdPath } from "./lib/workerd.js";
import { PG_HOST, PG_PORT, VALKEY_HOST, VALKEY_PORT } from "./test/workerd-server.js";

const PASS = 0,
  FAIL = 1,
  SKIP = 2,
  STATUS_LABEL_LI = ["PASSED", "FAILED", "SKIPPED"],
  BASE = "http://127.0.0.1:8787",
  TAIL_CHARS = 1200,
  REQUIRED_IMPORT_LI = ["length", "charCodeAt", "concat", "fromCharCodeArray", "fromCodePoint"],
  UNIT_CHECK_LI = [
    ["moon-unit-tests", "moon", ["test", "--target", "wasm-gc"]],
    ["bytes-bridge-tests", "bun", ["test", "test/bytes.test.js"]],
    ["tool-valkey-generated-check", "bun", ["tool/gen_valkey.mjs", "--check"]],
    ["tool-pg-types-generated-check", "bun", ["tool/gen_pg_types.mjs", "--check"]],
  ],
  result_li = [],
  record = (name, status, detail = "") => {
    result_li.push({ name, status, detail });
    console.log(STATUS_LABEL_LI[status] + " " + name + (detail ? ": " + detail : ""));
  },
  runCase = async (name, fn) => {
    try {
      await fn();
      record(name, PASS);
    } catch (error) {
      record(name, FAIL, errorMessage(error));
    }
  },
  runCmdCheck = async (name, cmd, arg_li, match_re) => {
    try {
      const result = await capture(cmd, arg_li),
        output = result.stdout + result.stderr;
      assert(result.exit_code === 0, output.slice(-TAIL_CHARS));
      const summary = output.split("\n").find((line) => match_re.test(line));
      record(name, PASS, summary?.trim() ?? "");
    } catch (error) {
      record(name, FAIL, errorMessage(error));
    }
  };

console.log("== build ==");
let build_ok = false;
try {
  const build = await buildWasm();
  assert(build.after < build.before, "optimized wasm is not smaller");
  record("moon-build-release-wasm-opt", PASS, build.summary);
  build_ok = true;
} catch (error) {
  record("moon-build-release-wasm-opt", FAIL, errorMessage(error));
}

let static_imports_ok = false;
if (build_ok) {
  try {
    const wasm = await inspectWasm(OPTIMIZED_WASM);
    console.log("optimized wasm size = " + wasm.size + " bytes");
    console.log("wasm:js-string imports = " + JSON.stringify(wasm.js_string_imports));
    console.log(
      "string constant globals = " +
        wasm.string_constants.length +
        " from wasm:js/string-constants",
    );
    for (const name of REQUIRED_IMPORT_LI) {
      assert(wasm.js_string_imports.includes(name), "missing wasm:js-string." + name);
    }
    assert(wasm.string_constants.length > 0, "missing imported string constants");
    static_imports_ok = true;
    record("wasm-js-string-builtins-imports", PASS);
  } catch (error) {
    record("wasm-js-string-builtins-imports", FAIL, errorMessage(error));
  }
} else {
  record("wasm-js-string-builtins-imports", SKIP, "build failed");
}

console.log("== unit ==");
for (const [name, cmd, arg_li] of UNIT_CHECK_LI) {
  await runCmdCheck(name, cmd, arg_li, /Total tests:|pass\b|up to date/);
}

console.log("== workerd ==");
const case_li = localCases(BASE);
if (!build_ok || !static_imports_ok) {
  for (const [name] of case_li) record(name, SKIP, "build or static import check failed");
} else {
  const workerd = workerdPath(),
    version = await capture(workerd, ["--version"]);
  console.log("workerd binary = " + workerd);
  console.log("workerd version = " + version.stdout.trim().replaceAll("\n", " / "));
  if (version.exit_code !== 0) {
    for (const [name] of case_li) record(name, SKIP, "workerd --version failed");
  } else {
    const tcp_server = startTcpEchoServer();
    console.log("tcp echo server = " + tcp_server.hostname + ":" + tcp_server.port);
    try {
      await withWorkerd(
        async (base) => {
          record("workerd-start", PASS);
          for (const [name, fn] of case_li) await runCase(name, fn);
        },
        BASE,
        false,
      );
    } catch (error) {
      record("workerd-start", FAIL, errorMessage(error));
      for (const [name] of case_li) record(name, SKIP, "workerd did not start");
    } finally {
      tcp_server.stop(true);
    }
  }
}

console.log("== integration ==");
const [valkey_ready, pg_ready] = await Promise.all([
    canConnect(VALKEY_HOST, VALKEY_PORT),
    canConnect(PG_HOST, PG_PORT),
  ]),
  integration_case_li = [
    [
      "integration-valkey",
      valkey_ready,
      "test/valkey.test.js",
      "Valkey not reachable at " + VALKEY_HOST + ":" + VALKEY_PORT,
    ],
    [
      "integration-pg",
      pg_ready,
      "test/pg.test.js",
      "PostgreSQL not reachable at " + PG_HOST + ":" + PG_PORT,
    ],
    [
      "integration-cache",
      valkey_ready && pg_ready,
      "test/cache.test.js",
      "needs both Valkey and PostgreSQL",
    ],
  ];
let integration_skipped = 0;
for (const [name, ready, script, skip_detail] of integration_case_li) {
  if (!ready) {
    record(name, SKIP, skip_detail);
    ++integration_skipped;
    continue;
  }
  await runCmdCheck(name, "bun", [script], /^PASS /);
}

const failed_li = result_li.filter((item) => item.status === FAIL),
  skipped_li = result_li.filter((item) => item.status === SKIP),
  passed_li = result_li.filter((item) => item.status === PASS);
console.log(
  "\nSUMMARY passed=" +
    passed_li.length +
    " failed=" +
    failed_li.length +
    " skipped=" +
    skipped_li.length,
);
if (failed_li.length > 0) console.log("FAILED: " + failed_li.map((item) => item.name).join(", "));
if (skipped_li.length > 0) {
  console.log("NOT EXECUTED: " + skipped_li.map((item) => item.name).join(", "));
}
process.exit(failed_li.length > 0 || skipped_li.length > integration_skipped ? 1 : 0);
