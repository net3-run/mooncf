import {
  PG_DATABASE,
  PG_HOST,
  PG_PORT,
  PG_USER,
  assertIncludes,
  pgQuery,
  requestOk,
  runSuite,
  toQuery,
} from "./workerd-server.js";

const EXPECTED_PART_LI = [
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
];

await runSuite("pg-integration", async (base, check) => {
  await check("scram-query-transaction-error", async () => {
    const body = await requestOk(base, "/pg?" + pgQuery());
    for (const part of EXPECTED_PART_LI) {
      assertIncludes(body.output, part, "pg");
    }
  });
  await check("wrong-password", async () => {
    const body = await requestOk(base, "/pg?" + pgQuery("wrong-password"));
    assertIncludes(body.output, "28P01", "wrong password");
    assertIncludes(body.output, "PG_SERVER_ERROR", "wrong password");
  });
  await check("connection-error", async () => {
    const query = toQuery([
        ["host", PG_HOST === "127.0.0.1" ? "127.0.0.1" : PG_HOST],
        ["port", 1],
        ["database", PG_DATABASE],
        ["user", PG_USER],
        ["password", "x"],
        ["tls", 0],
      ]),
      body = await requestOk(base, "/pg?" + query);
    assertIncludes(body.output, "PG_TRANSPORT_ERROR", "pg connection error");
  });
});
