#!/usr/bin/env -S bun
import { buildWasm } from "./lib/build.js";
import { startTcpEchoServer } from "./lib/tcp-server.js";
import { run, workerdPath } from "./lib/workerd.js";

const result = await buildWasm();
console.log("built " + result.output + " (" + result.after + " bytes)");
const tcp_server = startTcpEchoServer();
console.log("tcp echo server = " + tcp_server.hostname + ":" + tcp_server.port);
try {
  await run(workerdPath(), ["serve", "workerd.capnp"]);
} finally {
  tcp_server.stop(true);
}
