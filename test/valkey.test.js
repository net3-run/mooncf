import {
  VALKEY_HOST,
  assert,
  assertIncludes,
  requestOk,
  runSuite,
  toQuery,
  valkeyQuery,
} from "./workerd-server.js";

const KV_PART_LI = [
    "get=hello 你好",
    "incr=1",
    "incrby=42",
    "ttl_positive=true",
    "setnx=false",
    "mget=1,2,<nil>",
    "del=true",
  ],
  COLLECTION_PART_LI = [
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
  ],
  PIPELINE_PART_LI = [
    "pipeline_ok=true",
    "pipeline_get=8",
    "tx_len=3",
    "tx_get=ab",
    "exec_ok=true",
    "discard=true",
    "after_discard=manual",
  ],
  assertAll = (output, part_li, label) => {
    for (const part of part_li) assertIncludes(output, part, label);
  };

await runSuite("valkey-integration", async (base, check) => {
  await check("ping", async () => {
    const body = await requestOk(base, "/valkey-ping?" + valkeyQuery([["timeout_ms", 3000]]));
    assert(body.output === "PONG", "expected PONG, got " + body.output);
  });
  await check("kv", async () => {
    const body = await requestOk(base, "/valkey?" + valkeyQuery([["key", "mooncf:it:kv"]]));
    assertAll(body.output, KV_PART_LI, "kv");
  });
  await check("collections", async () => {
    const body = await requestOk(
      base,
      "/valkey-collections?" + valkeyQuery([["key", "mooncf:it:coll"]]),
    );
    assertAll(body.output, COLLECTION_PART_LI, "collections");
  });
  await check("pipeline-transaction", async () => {
    const body = await requestOk(
      base,
      "/valkey-pipeline?" + valkeyQuery([["key", "mooncf:it:pipe"]]),
    );
    assertAll(body.output, PIPELINE_PART_LI, "pipeline");
  });
  await check("connection-error", async () => {
    const query = toQuery([
        ["host", VALKEY_HOST === "127.0.0.1" ? "127.0.0.1" : VALKEY_HOST],
        ["port", 1],
        ["timeout_ms", 1000],
      ]),
      body = await requestOk(base, "/valkey-ping?" + query);
    assertIncludes(body.output, "VALKEY_ERROR", "connection error");
  });
});
