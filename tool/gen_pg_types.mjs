#!/usr/bin/env -S bun
// Generate cfpg/type_generated.mbt from tool/pg_types.json.
// Usage: bun tool/gen_pg_types.mjs [--input file] [--output file] [--check]

import { readFileSync } from "node:fs";
import { parseGenArgs, specRelPath, writeOrCheck } from "./gen.js";

const { input, output, check } = parseGenArgs(
    "tool/pg_types.json",
    "cfpg/type_generated.mbt",
    "Usage: bun tool/gen_pg_types.mjs [--input file] [--output file] [--check]",
  ),
  data = JSON.parse(readFileSync(input, "utf8")),
  out_li = [
    "// GEN BY tool/gen_pg_types.mjs , DON'T EDIT",
    "// source: " + specRelPath(input),
    "",
    "///|",
    "/// PostgreSQL type OIDs (pg_type.oid).",
  ],
  seen = new Set();

for (const entry of [...data.oid].sort((a, b) => a.name.localeCompare(b.name))) {
  if (seen.has(entry.name)) throw new Error("duplicate oid name: " + entry.name);
  seen.add(entry.name);
  if (!Number.isInteger(entry.value)) throw new Error("invalid oid value for " + entry.name);
  out_li.push("pub const OID_" + entry.name + " : Int32 = " + entry.value, "");
}

out_li.push("///|", "/// PostgreSQL ErrorResponse field tag bytes.");
for (const entry of [...data.error_field].sort((a, b) => a.name.localeCompare(b.name))) {
  if ([...entry.value].length !== 1) throw new Error("error_field must be one char: " + entry.name);
  const code = entry.value.charCodeAt(0);
  out_li.push("pub const ERR_FIELD_" + entry.name + " : Byte = " + code, "");
}

writeOrCheck(
  output,
  out_li.join("\n").trimEnd() + "\n",
  check,
  "pg generated types",
  data.oid.length + " oids",
);
