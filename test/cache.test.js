import {
  PG_DATABASE,
  PG_HOST,
  PG_PASSWORD,
  PG_PORT,
  PG_USER,
  VALKEY_HOST,
  VALKEY_PORT,
  assertIncludes,
  requestOk,
  runSuite,
  toQuery,
} from "./workerd-server.js";

const PARAMS = toQuery([
  ["redis_host", VALKEY_HOST],
  ["redis_port", VALKEY_PORT],
  ["pg_host", PG_HOST],
  ["pg_port", PG_PORT],
  ["database", PG_DATABASE],
  ["user", PG_USER],
  ["password", PG_PASSWORD],
  ["tls", 0],
]);

await runSuite("cache-integration", async (base, check) => {
  const key = "mooncf:it:cache:" + Date.now(),
    path = "/cache?" + PARAMS + "&" + toQuery([["key", key]]);
  await check("cache-aside", async () => {
    const first = await requestOk(base, path);
    for (const part of ["hit=false", "source=pg", "value=pg:" + key, "cached=true"]) {
      assertIncludes(first.output, part, "cache first");
    }
    const second = await requestOk(base, path);
    for (const part of ["hit=true", "source=valkey", "value=pg:" + key]) {
      assertIncludes(second.output, part, "cache second");
    }
  });
});
