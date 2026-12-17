#!/usr/bin/env -S bun
import { join } from "node:path";
import { buildWasm } from "./lib/build.js";
import { checkTcpHttp, onlineCases } from "./lib/cases.js";
import { retry, waitFor } from "./lib/check.js";
import { cloudflare } from "./lib/cloudflare.js";
import { ROOT } from "./lib/workerd.js";

const APP_NAME = process.env.CF_WORKER_NAME ?? "mooncf-app",
  UPSTREAM_NAME = process.env.CF_UPSTREAM_NAME ?? "mooncf-upstream";

const client = await cloudflare(),
  build = await buildWasm();
console.log("optimized wasm = " + build.summary);

const [wasm, index_source, wasm_source, bytes_source, socket_source, crypto_source, upstream_source] =
  await Promise.all([
    Bun.file(join(ROOT, build.output)).arrayBuffer(),
    Bun.file(join(ROOT, "src/worker/index.js")).text(),
    Bun.file(join(ROOT, "src/worker/wasm.js")).text(),
    Bun.file(join(ROOT, "src/worker/bytes.js")).text(),
    Bun.file(join(ROOT, "src/worker/socket.js")).text(),
    Bun.file(join(ROOT, "src/worker/crypto.js")).text(),
    Bun.file(join(ROOT, "src/worker/upstream.js")).text(),
  ]);

const upstream = await client.upload(UPSTREAM_NAME, "upstream.js", {
  "upstream.js": upstream_source,
});
console.log("uploaded worker " + UPSTREAM_NAME + " (etag " + upstream.etag + ")");

const app = await client.upload(
  APP_NAME,
  "index.js",
  {
    "index.js": index_source,
    "wasm.js": wasm_source,
    "bytes.js": bytes_source,
    "socket.js": socket_source,
    "crypto.js": crypto_source,
    "mooncf.wasm": wasm,
  },
  [{ type: "service", name: "UPSTREAM", service: UPSTREAM_NAME }],
);
console.log("uploaded worker " + APP_NAME + " (etag " + app.etag + ")");

await client.enableSubdomain(UPSTREAM_NAME);
await client.enableSubdomain(APP_NAME);
console.log("enabled workers.dev subdomain for both workers");

const base = await client.workersDevBase(APP_NAME);
console.log("deployed URL = " + base);

const ready = await waitFor(async () => {
  const response = await fetch(base + "/");
  return response.status === 200;
}, 30, 1000);
if (!ready) {
  throw new Error("deployed worker did not become ready at " + base);
}

const case_li = onlineCases(base);
if (process.env.CF_TEST_TCP === "1") {
  case_li.push(["online-tcp", () => checkTcpHttp(base)]);
}

let failed = 0;
for (const [name, fn] of case_li) {
  try {
    const result = await retry(fn, 6, 1000);
    console.log("PASS " + name + " " + JSON.stringify(result));
  } catch (error) {
    console.log("FAIL " + name + " " + String(error?.message ?? error));
    ++failed;
  }
}
if (failed > 0) process.exit(1);
