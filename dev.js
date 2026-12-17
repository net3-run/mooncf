#!/usr/bin/env -S bun
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { buildWasm } from "./lib/build.js";
import { capnpText, loadStageEnv } from "./lib/conf.js";
import { startTcpEchoServer } from "./lib/tcp-server.js";
import { ROOT, run, workerdPath } from "./lib/workerd.js";

const result = await buildWasm(),
  stage_env = await loadStageEnv("dev"),
  base_capnp = readFileSync(join(ROOT, "workerd.capnp"), "utf8"),
  extra_binding = Object.entries(stage_env)
    .map(
      ([name, value]) =>
        "          ( name = " + capnpText(name) + ", text = " + capnpText(value) + " )",
    )
    .join(",\n"),
  dev_capnp = base_capnp.replace(
    '          ( name = "UPSTREAM", service = "upstream" )',
    '          ( name = "UPSTREAM", service = "upstream" ),\n' + extra_binding,
  );
if (dev_capnp === base_capnp) {
  throw new Error("failed to inject dev env bindings into workerd.capnp");
}
writeFileSync(join(ROOT, "workerd.dev.capnp"), dev_capnp);
console.log("built " + result.output + " (" + result.after + " bytes)");
console.log("dev env = " + Object.keys(stage_env).join(","));
const tcp_server = startTcpEchoServer();
console.log("tcp echo server = " + tcp_server.hostname + ":" + tcp_server.port);
try {
  await run(workerdPath(), ["serve", "workerd.dev.capnp"]);
} finally {
  tcp_server.stop(true);
}
