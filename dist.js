#!/usr/bin/env -S bun
import { join } from "node:path";
import { buildWasm } from "./lib/build.js";
import { onlineCases } from "./lib/cases.js";
import { STATUS_OK, errorMessage, retry, waitFor } from "./lib/check.js";
import { cloudflare } from "./lib/cloudflare.js";
import { envBindings, loadStageEnv, loadWorkerName } from "./lib/conf.js";
import { ROOT } from "./lib/workerd.js";

const APP_NAME = process.env.CF_WORKER_NAME ?? (await loadWorkerName("cf")),
  WORKER_FILE_LI = ["index.js", "wasm.js", "bytes.js", "socket.js", "crypto.js"],
  READY_ATTEMPTS = 30,
  READY_DELAY_MS = 1000,
  RETRY_ATTEMPTS = 6,
  RETRY_DELAY_MS = 1000,
  stage_env = await loadStageEnv("cf"),
  env_binding_li = envBindings(stage_env);

const client = await cloudflare(),
  build = await buildWasm();
console.log("optimized wasm = " + build.summary);
console.log(
  "worker = " + APP_NAME + ", env vars = " + Object.keys(stage_env).join(","),
);

const [wasm, ...source_li] = await Promise.all([
    Bun.file(join(ROOT, build.output)).arrayBuffer(),
    ...WORKER_FILE_LI.map((name) => Bun.file(join(ROOT, "src/worker", name)).text()),
  ]),
  app_files = { "mooncf.wasm": wasm };
WORKER_FILE_LI.forEach((name, idx) => {
  app_files[name] = source_li[idx];
});

const app = await client.upload(APP_NAME, "index.js", app_files, env_binding_li);
console.log("uploaded worker " + APP_NAME + " (etag " + app.etag + ")");

await client.enableSubdomain(APP_NAME);
console.log("enabled workers.dev subdomain for worker");

const base = await client.workersDevBase(APP_NAME);
console.log("deployed URL = " + base);

const ready = await waitFor(async () => {
  const response = await fetch(base + "/");
  return response.status === STATUS_OK;
}, READY_ATTEMPTS, READY_DELAY_MS);
if (!ready) {
  throw new Error("deployed worker did not become ready at " + base);
}

const case_li = onlineCases(base, process.env.CF_TEST_DATA === "0" ? {} : stage_env);

let failed = 0;
for (const [name, fn] of case_li) {
  try {
    const result = await retry(fn, RETRY_ATTEMPTS, RETRY_DELAY_MS);
    console.log("PASS " + name + " " + JSON.stringify(result));
  } catch (error) {
    console.log("FAIL " + name + " " + errorMessage(error));
    ++failed;
  }
}
if (failed > 0) process.exit(1);
