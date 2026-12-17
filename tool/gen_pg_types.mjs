#!/usr/bin/env -S bun
// Generate src/pg/type_generated.mbt from tool/pg_types.json.
// Usage: bun tool/gen_pg_types.mjs [--input file] [--output file] [--check]

import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { join } from "node:path";

const ROOT = join(import.meta.dirname, "..");
const args = process.argv.slice(2);
let input = join(ROOT, "tool/pg_types.json");
let output = join(ROOT, "src/pg/type_generated.mbt");
let check = false;
for (let i = 0; i < args.length; ++i) {
  const arg = args[i];
  if (arg === "--input") input = args[++i];
  else if (arg === "--output") output = args[++i];
  else if (arg === "--check") check = true;
  else if (arg === "--help" || arg === "-h") {
    console.log("Usage: bun tool/gen_pg_types.mjs [--input file] [--output file] [--check]");
    process.exit(0);
  } else {
    throw new Error("unknown argument: " + arg);
  }
}

const data = JSON.parse(readFileSync(input, "utf8"));
const specRel = input.startsWith(ROOT) ? input.slice(ROOT.length + 1) : input;
const out = [
  "// GEN BY tool/gen_pg_types.mjs , DON'T EDIT",
  "// source: " + specRel,
  "",
  "///|",
  "/// PostgreSQL type OIDs (pg_type.oid).",
];

const seen = new Set();
for (const entry of [...data.oid].sort((a, b) => a.name.localeCompare(b.name))) {
  if (seen.has(entry.name)) throw new Error("duplicate oid name: " + entry.name);
  seen.add(entry.name);
  if (!Number.isInteger(entry.value)) throw new Error("invalid oid value for " + entry.name);
  out.push(`pub const OID_${entry.name} : Int32 = ${entry.value}`);
  out.push("");
}

out.push("///|", "/// PostgreSQL ErrorResponse field tag bytes.");
for (const entry of [...data.error_field].sort((a, b) => a.name.localeCompare(b.name))) {
  if ([...entry.value].length !== 1) throw new Error("error_field must be one char: " + entry.name);
  const code = entry.value.charCodeAt(0);
  out.push(`pub const ERR_FIELD_${entry.name} : Byte = ${code}`);
  out.push("");
}

const content = out.join("\n").replace(/\n+$/, "\n");
if (check) {
  if (!existsSync(output)) {
    console.error("generated file missing: " + output);
    process.exit(1);
  }
  if (readFileSync(output, "utf8") !== content) {
    console.error("generated file is out of date: " + output);
    process.exit(1);
  }
  console.log("pg generated types are up to date (" + data.oid.length + " oids)");
} else {
  writeFileSync(output, content);
  console.log("generated " + output + " (" + data.oid.length + " oids)");
}
