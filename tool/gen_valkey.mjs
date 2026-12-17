#!/usr/bin/env -S bun
// Generate src/valkey/cmd_generated.mbt from a concise command spec.
// Usage:
//   bun tool/gen_valkey.mjs [--input tool/valkey_commands.json] [--output src/valkey/cmd_generated.mbt] [--check]

import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { join } from "node:path";

const ROOT = join(import.meta.dirname, "..");
const args = process.argv.slice(2);
let input = join(ROOT, "tool/valkey_commands.json");
let output = join(ROOT, "src/valkey/cmd_generated.mbt");
let check = false;
for (let i = 0; i < args.length; ++i) {
  const arg = args[i];
  if (arg === "--input") input = args[++i];
  else if (arg === "--output") output = args[++i];
  else if (arg === "--check") check = true;
  else if (arg === "--help" || arg === "-h") {
    console.log("Usage: bun tool/gen_valkey.mjs [--input file] [--output file] [--check]");
    process.exit(0);
  } else {
    throw new Error("unknown argument: " + arg);
  }
}

const ident = (name) => name.toLowerCase().replace(/[^a-z0-9]+/g, "_");
const constName = (name) => "CMD_" + name.toUpperCase().replace(/[^A-Z0-9]+/g, "_");
const camel = (name) =>
  name
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .filter(Boolean)
    .map((part, index) => (index === 0 ? part : part[0].toUpperCase() + part.slice(1)))
    .join("");

const scalarType = (kind) => {
  switch (kind) {
    case "text":
      return "String";
    case "int":
      return "Int64";
    case "float":
      return "Double";
    default:
      throw new Error("unsupported scalar kind: " + kind);
  }
};
const repeatType = (kind) => {
  switch (kind) {
    case "texts":
      return "Array[String]";
    case "ints":
      return "Array[Int64]";
    case "text_pairs":
      return "Array[(String, String)]";
    case "zadds":
      return "Array[(Double, String)]";
    default:
      throw new Error("unsupported repeat kind: " + kind);
  }
};

const emitArg = (kind, name) => {
  switch (kind) {
    case "text":
      return `text(${name})`;
    case "int":
      return `int(${name})`;
    case "float":
      return `float(${name})`;
    default:
      throw new Error("unsupported scalar kind: " + kind);
  }
};
const emitPush = (kind, name) => {
  switch (kind) {
    case "texts":
      return [`for item in ${name} {`, `  args.push(text(item))`, `}`];
    case "ints":
      return [`for item in ${name} {`, `  args.push(int(item))`, `}`];
    case "text_pairs":
      return [
        `for pair in ${name} {`,
        `  args.push(text(pair.0))`,
        `  args.push(text(pair.1))`,
        `}`,
      ];
    case "zadds":
      return [
        `for pair in ${name} {`,
        `  args.push(float(pair.0))`,
        `  args.push(text(pair.1))`,
        `}`,
      ];
    default:
      throw new Error("unsupported repeat kind: " + kind);
  }
};

const data = JSON.parse(readFileSync(input, "utf8"));
if (!Array.isArray(data.commands)) throw new Error("spec must contain commands array");
const seen = new Set();
const commands = [...data.commands].sort((a, b) => a.name.localeCompare(b.name));
for (const command of commands) {
  if (!command.name || typeof command.name !== "string") throw new Error("missing command name");
  if (seen.has(command.name)) throw new Error("duplicate command: " + command.name);
  seen.add(command.name);
  if (!Array.isArray(command.args) || command.args.length === 0)
    throw new Error("command " + command.name + " needs args");
}

const out = [];
const specRel = input.startsWith(ROOT) ? input.slice(ROOT.length + 1) : input;
out.push(
  "// GEN BY tool/gen_valkey.mjs , DON'T EDIT",
  "// source: " + specRel,
  "",
  "///|",
  "/// Generated Valkey command name tokens.",
  "pub let command_names : Array[(String, String)] = [",
);
for (const command of commands) {
  out.push(`  ("${constName(command.name)}", "${command.name}"),`);
}
out.push("]", "");

for (const command of commands) {
  const params = [];
  const body = [];
  for (const token of command.args) {
    if (typeof token === "string") {
      body.push(`  args.push(text(${JSON.stringify(token)}))`);
    } else if (token && typeof token === "object" && typeof token.p === "string") {
      if (!params.includes(token.p)) params.push(token.p);
      body.push(`  args.push(${emitArg(token.kind, token.p)})`);
    } else {
      throw new Error("invalid arg token in " + command.name);
    }
  }
  const fnName = "args_" + camel(command.name);
  if (command.repeat) {
    const r = command.repeat;
    if (!r || typeof r.p !== "string" || typeof r.kind !== "string")
      throw new Error("invalid repeat in " + command.name);
    if (!params.includes(r.p)) params.push(r.p);
    body.push(...emitPush(r.kind, r.p).map((line) => "  " + line));
  }
  const signature = [];
  for (const param of params) {
    const token = [...command.args, command.repeat].find((t) => t && t.p === param);
    const kind = token.kind;
    const type = command.repeat && command.repeat.p === param ? repeatType(kind) : scalarType(kind);
    signature.push(`${param} : ${type}`);
  }
  out.push("///|");
  out.push(`pub fn ${fnName}(${signature.join(", ")}) -> Array[Arg] {`);
  out.push("  let args : Array[Arg] = []");
  out.push(...body);
  out.push("  args");
  out.push("}", "");
  out.push("///|");
  out.push(`pub const ${constName(command.name)} : String = ${JSON.stringify(command.name)}`);
  out.push("");
}

const content = out.join("\n").replace(/\n+$/, "\n");
if (check) {
  if (!existsSync(output)) {
    console.error("generated file missing: " + output);
    process.exit(1);
  }
  const current = readFileSync(output, "utf8");
  if (current !== content) {
    console.error("generated file is out of date: " + output);
    process.exit(1);
  }
  console.log("valkey generated code is up to date (" + commands.length + " commands)");
} else {
  writeFileSync(output, content);
  console.log("generated " + output + " (" + commands.length + " commands)");
}
