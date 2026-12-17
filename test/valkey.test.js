import {
  assert,
  assertIncludes,
  finish,
  requestJson,
  withWorkerd,
} from "./workerd-server.js";

const host = process.env.VALKEY_HOST ?? "127.0.0.1";
const port = Number(process.env.VALKEY_PORT ?? 22100);
const errors = [];

const check = async (name, fn) => {
  try {
    await fn();
    console.log("  passed " + name);
  } catch (error) {
    errors.push(name + ": " + String(error?.message ?? error));
  }
};

await withWorkerd(async (base) => {
  const q = "host=" + encodeURIComponent(host) + "&port=" + port;
  await check("ping", async () => {
    const body = await requestJson(base, "/valkey-ping?" + q + "&timeout_ms=3000");
    assert(body.output === "PONG", "expected PONG, got " + body.output);
  });
  await check("kv", async () => {
    const body = await requestJson(base, "/valkey?" + q + "&key=mooncf:it:kv");
    assertIncludes(body.output, "get=hello 你好", "kv");
    assertIncludes(body.output, "incr=1", "kv");
    assertIncludes(body.output, "incrby=42", "kv");
    assertIncludes(body.output, "ttl_positive=true", "kv");
    assertIncludes(body.output, "setnx=false", "kv");
    assertIncludes(body.output, "mget=1,2,<nil>", "kv");
    assertIncludes(body.output, "del=true", "kv");
  });
  await check("collections", async () => {
    const body = await requestJson(base, "/valkey-collections?" + q + "&key=mooncf:it:coll");
    for (const part of [
      "hset=2",
      "hget=v1",
      "hgetall=v1,v2",
      "hinc=3",
      "hlen=3",
      "lrange=a,b,c",
      "lpop=a",
      "llen=2",
      "sadd=2",
      "sismember=true",
      "scard=2",
      "zadd=2",
      "zrange=one,two",
      "zws=one=1.5,two=2.5",
      "zscore=2.5",
      "zcard=2",
      "scan_all=4",
    ]) {
      assertIncludes(body.output, part, "collections");
    }
  });
  await check("pipeline-transaction", async () => {
    const body = await requestJson(base, "/valkey-pipeline?" + q + "&key=mooncf:it:pipe");
    assertIncludes(body.output, "pipeline_ok=true", "pipeline");
    assertIncludes(body.output, "pipeline_get=8", "pipeline");
    assertIncludes(body.output, "tx_len=3", "pipeline");
    assertIncludes(body.output, "tx_get=ab", "pipeline");
    assertIncludes(body.output, "exec_ok=true", "pipeline");
    assertIncludes(body.output, "discard=true", "pipeline");
    assertIncludes(body.output, "after_discard=manual", "pipeline");
  });
  await check("connection-error", async () => {
    const body = await requestJson(base, "/valkey-ping?host=127.0.0.1&port=1&timeout_ms=1000");
    assertIncludes(body.output, "VALKEY_ERROR", "connection error");
  });
});

finish("valkey-integration", errors);
