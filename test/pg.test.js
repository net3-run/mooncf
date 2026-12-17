import {
  assert,
  assertIncludes,
  finish,
  requestJson,
  withWorkerd,
} from "./workerd-server.js";

const host = process.env.PG_HOST ?? "127.0.0.1";
const port = Number(process.env.PG_PORT ?? 25432);
const database = process.env.PG_DATABASE ?? "demo";
const user = process.env.PG_USER ?? "demo";
const password = process.env.PG_PASSWORD ?? "local-secret";
const errors = [];

const check = async (name, fn) => {
  try {
    await fn();
    console.log("  passed " + name);
  } catch (error) {
    errors.push(name + ": " + String(error?.message ?? error));
  }
};

const query = `host=${encodeURIComponent(host)}&port=${port}&database=${encodeURIComponent(database)}&user=${encodeURIComponent(user)}`;

await withWorkerd(async (base) => {
  await check("scram-query-transaction-error", async () => {
    const body = await requestJson(base, "/pg?" + query + "&password=" + encodeURIComponent(password) + "&tls=0");
    for (const part of [
      "row=你好",
      "n=42",
      "flag=true",
      "data_len=2",
      "data=00ff",
      "empty=true",
      "score=3.5",
      "inserted=1",
      "after_rollback=0",
      "after_commit=2",
      'error=42P01:relation "no_such_table_mooncf" does not exist',
      "server_version=",
    ]) {
      assertIncludes(body.output, part, "pg");
    }
  });
  await check("wrong-password", async () => {
    const body = await requestJson(base, "/pg?" + query + "&password=wrong-password&tls=0");
    assertIncludes(body.output, "28P01", "wrong password");
    assertIncludes(body.output, "PG_SERVER_ERROR", "wrong password");
  });
  await check("connection-error", async () => {
    const body = await requestJson(
      base,
      `/pg?host=127.0.0.1&port=1&database=demo&user=demo&password=x&tls=0`,
    );
    assertIncludes(body.output, "PG_TRANSPORT_ERROR", "pg connection error");
  });
});

finish("pg-integration", errors);
