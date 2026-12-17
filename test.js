#!/usr/bin/env -S bun
import { buildWasm, OPTIMIZED_WASM } from "./lib/build.js";
import { localCases } from "./lib/cases.js";
import { assert, waitFor } from "./lib/check.js";
import { startTcpEchoServer } from "./lib/tcp-server.js";
import { inspectWasm } from "./lib/wasm.js";
import { capture, ROOT, workerdPath } from "./lib/workerd.js";

const BASE = "http://127.0.0.1:8787",
  result_li = [];

const record = (name, status, detail = "") => {
  result_li.push({ name, status, detail });
  console.log(status.toUpperCase() + " " + name + (detail ? ": " + detail : ""));
};

const runCase = async (name, fn) => {
  try {
    await fn();
    record(name, "passed");
  } catch (error) {
    record(name, "failed", String(error?.message ?? error));
  }
};

console.log("== build ==");
let build_ok = false;
try {
  const build = await buildWasm();
  assert(build.after < build.before, "optimized wasm is not smaller");
  record("moon-build-release-wasm-opt", "passed", build.summary);
  build_ok = true;
} catch (error) {
  record("moon-build-release-wasm-opt", "failed", String(error?.message ?? error));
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
    for (const name of ["length", "charCodeAt", "concat", "fromCharCodeArray", "fromCodePoint"]) {
      assert(wasm.js_string_imports.includes(name), "missing wasm:js-string." + name);
    }
    assert(wasm.string_constants.length > 0, "missing imported string constants");
    static_imports_ok = true;
    record("wasm-js-string-builtins-imports", "passed");
  } catch (error) {
    record("wasm-js-string-builtins-imports", "failed", String(error?.message ?? error));
  }
} else {
  record("wasm-js-string-builtins-imports", "skipped", "build failed");
}

console.log("== unit ==");
const unit_checks = [
  ["moon-unit-tests", "moon", ["test", "--target", "wasm-gc"]],
  ["bytes-bridge-tests", "bun", ["test", "test/bytes.test.js"]],
  ["tool-valkey-generated-check", "bun", ["tool/gen_valkey.mjs", "--check"]],
  ["tool-pg-types-generated-check", "bun", ["tool/gen_pg_types.mjs", "--check"]],
];
for (const [name, cmd, cmd_args] of unit_checks) {
  try {
    const result = await capture(cmd, cmd_args);
    assert(result.exit_code === 0, (result.stdout + result.stderr).slice(-1200));
    const summary = (result.stdout + result.stderr)
      .split("\n")
      .find((line) => /Total tests:|pass\b|up to date/.test(line));
    record(name, "passed", summary?.trim() ?? "");
  } catch (error) {
    record(name, "failed", String(error?.message ?? error));
  }
}

console.log("== workerd ==");
const case_li = localCases(BASE);
if (!build_ok || !static_imports_ok) {
  for (const [name] of case_li) record(name, "skipped", "build or static import check failed");
} else {
  const workerd = workerdPath(),
    version = await capture(workerd, ["--version"]);
  console.log("workerd binary = " + workerd);
  console.log("workerd version = " + version.stdout.trim().replaceAll("\n", " / "));
  if (version.exit_code !== 0) {
    for (const [name] of case_li) record(name, "skipped", "workerd --version failed");
  } else {
    const tcp_server = startTcpEchoServer();
    console.log("tcp echo server = " + tcp_server.hostname + ":" + tcp_server.port);
    const server = Bun.spawn([workerd, "serve", "workerd.capnp"], {
        cwd: ROOT,
        stdout: "inherit",
        stderr: "inherit",
      }),
      ready = await waitFor(async () => {
        const response = await fetch(BASE + "/");
        return response.status === 200;
      }, 100, 100);
    if (!ready) {
      record("workerd-start", "failed", "server did not become ready on " + BASE);
      for (const [name] of case_li) record(name, "skipped", "workerd did not start");
    } else {
      record("workerd-start", "passed");
      for (const [name, fn] of case_li) await runCase(name, fn);
    }
    server.kill();
    await server.exited;
    tcp_server.stop(true);
  }
}

console.log("== integration ==");
const canConnect = async (host, port) => {
  try {
    const socket = await Bun.connect({
      hostname: host,
      port,
      socket: {
        data() {},
        open() {},
        error() {},
        connectError() {},
      },
    });
    socket.end();
    return true;
  } catch {
    return false;
  }
};
const valkey_host = process.env.VALKEY_HOST ?? "127.0.0.1",
  valkey_port = Number(process.env.VALKEY_PORT ?? 22100),
  pg_host = process.env.PG_HOST ?? "127.0.0.1",
  pg_port = Number(process.env.PG_PORT ?? 25432);
const valkey_ready = await canConnect(valkey_host, valkey_port),
  pg_ready = await canConnect(pg_host, pg_port);
let integration_skipped = 0;
const integration_cases = [
  [
    "integration-valkey",
    valkey_ready,
    "test/valkey.test.js",
    "Valkey not reachable at " + valkey_host + ":" + valkey_port,
  ],
  [
    "integration-pg",
    pg_ready,
    "test/pg.test.js",
    "PostgreSQL not reachable at " + pg_host + ":" + pg_port,
  ],
  [
    "integration-cache",
    valkey_ready && pg_ready,
    "test/cache.test.js",
    "needs both Valkey and PostgreSQL",
  ],
];
for (const [name, ready, script, skip_detail] of integration_cases) {
  if (!ready) {
    record(name, "skipped", skip_detail);
    ++integration_skipped;
    continue;
  }
  try {
    const result = await capture("bun", [script]);
    if (result.exit_code !== 0) {
      throw new Error((result.stdout + result.stderr).slice(-1200));
    }
    const summary = (result.stdout + result.stderr)
      .split("\n")
      .find((line) => line.startsWith("PASS "));
    record(name, "passed", summary?.trim() ?? "");
  } catch (error) {
    record(name, "failed", String(error?.message ?? error));
  }
}

const failed_li = result_li.filter((item) => item.status === "failed"),
  skipped_li = result_li.filter((item) => item.status === "skipped"),
  passed_li = result_li.filter((item) => item.status === "passed");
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
