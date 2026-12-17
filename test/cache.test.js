import {
  assertIncludes,
  finish,
  requestJson,
  withWorkerd,
} from "./workerd-server.js";

const errors = [];
const check = async (name, fn) => {
  try {
    await fn();
    console.log("  passed " + name);
  } catch (error) {
    errors.push(name + ": " + String(error?.message ?? error));
  }
};

const params = [
  "redis_host=" + encodeURIComponent(process.env.VALKEY_HOST ?? "127.0.0.1"),
  "redis_port=" + Number(process.env.VALKEY_PORT ?? 22100),
  "pg_host=" + encodeURIComponent(process.env.PG_HOST ?? "127.0.0.1"),
  "pg_port=" + Number(process.env.PG_PORT ?? 25432),
  "database=" + encodeURIComponent(process.env.PG_DATABASE ?? "demo"),
  "user=" + encodeURIComponent(process.env.PG_USER ?? "demo"),
  "password=" + encodeURIComponent(process.env.PG_PASSWORD ?? "local-secret"),
  "tls=0",
].join("&");

await withWorkerd(async (base) => {
  const key = "mooncf:it:cache:" + Date.now();
  await check("cache-aside", async () => {
    const first = await requestJson(base, "/cache?" + params + "&key=" + encodeURIComponent(key));
    assertIncludes(first.output, "hit=false", "cache first");
    assertIncludes(first.output, "source=pg", "cache first");
    assertIncludes(first.output, "value=pg:" + key, "cache first");
    assertIncludes(first.output, "cached=true", "cache first");
    const second = await requestJson(base, "/cache?" + params + "&key=" + encodeURIComponent(key));
    assertIncludes(second.output, "hit=true", "cache second");
    assertIncludes(second.output, "source=valkey", "cache second");
    assertIncludes(second.output, "value=pg:" + key, "cache second");
  });
});

finish("cache-integration", errors);
