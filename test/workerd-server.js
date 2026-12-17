import {
  STATUS_OK,
  assert,
  assertIncludes,
  errorMessage,
  requestOk,
  toQuery,
} from "../lib/check.js";
import { withWorkerd } from "../lib/workerd.js";

const DEFAULT_VALKEY_PORT = 22100,
  DEFAULT_PG_PORT = 25432;

export const VALKEY_HOST = process.env.VALKEY_HOST ?? "127.0.0.1",
  VALKEY_PORT = Number(process.env.VALKEY_PORT ?? DEFAULT_VALKEY_PORT),
  PG_HOST = process.env.PG_HOST ?? "127.0.0.1",
  PG_PORT = Number(process.env.PG_PORT ?? DEFAULT_PG_PORT),
  PG_DATABASE = process.env.PG_DATABASE ?? "demo",
  PG_USER = process.env.PG_USER ?? "demo",
  PG_PASSWORD = process.env.PG_PASSWORD ?? "local-secret",
  valkeyQuery = (extra_li = []) =>
    toQuery([
      ["host", VALKEY_HOST],
      ["port", VALKEY_PORT],
      ...extra_li,
    ]),
  pgQuery = (password = PG_PASSWORD, tls = 0) =>
    toQuery([
      ["host", PG_HOST],
      ["port", PG_PORT],
      ["database", PG_DATABASE],
      ["user", PG_USER],
      ["password", password],
      ["tls", tls],
    ]),
  runSuite = async (name, fn) => {
    const error_li = [],
      check = async (case_name, case_fn) => {
        try {
          await case_fn();
          console.log("  passed " + case_name);
        } catch (error) {
          error_li.push(case_name + ": " + errorMessage(error));
        }
      };
    await withWorkerd((base) => fn(base, check));
    if (error_li.length > 0) {
      for (const error of error_li) console.error("FAIL " + name + ": " + error);
      process.exit(1);
    }
    console.log("PASS " + name);
  };

export { STATUS_OK, assert, assertIncludes, requestOk, toQuery };
