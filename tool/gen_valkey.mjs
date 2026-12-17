#!/usr/bin/env -S bun
// Generate cfvk/cmd_generated.mbt from a concise command spec.
// Usage:
//   bun tool/gen_valkey.mjs [--input tool/valkey_commands.json] [--output cfvk/cmd_generated.mbt] [--check]

import { readFileSync } from "node:fs";
import { parseGenArgs, specRelPath, writeOrCheck } from "./gen.js";

const SCALAR_TYPE_MAP = { text: "String", int: "Int64", float: "Double" },
  REPEAT_TYPE_MAP = {
    texts: "Array[String]",
    ints: "Array[Int64]",
    text_pairs: "Array[(String, String)]",
    zadds: "Array[(Double, String)]",
  },
  constName = (name) => "CMD_" + name.toUpperCase().replaceAll(/[^A-Z0-9]+/g, "_"),
  camel = (name) =>
    name
      .toLowerCase()
      .split(/[^a-z0-9]+/)
      .filter(Boolean)
      .map((part, index) => (index === 0 ? part : part[0].toUpperCase() + part.slice(1)))
      .join(""),
  scalarType = (kind) => {
    const found = SCALAR_TYPE_MAP[kind];
    if (!found) throw new Error("unsupported scalar kind: " + kind);
    return found;
  },
  repeatType = (kind) => {
    const found = REPEAT_TYPE_MAP[kind];
    if (!found) throw new Error("unsupported repeat kind: " + kind);
    return found;
  },
  emitArg = (kind, name) => {
    if (!SCALAR_TYPE_MAP[kind]) throw new Error("unsupported scalar kind: " + kind);
    return kind + "(" + name + ")";
  },
  emitPush = (kind, name) => {
    switch (kind) {
      case "texts":
        return ["for item in " + name + " {", "  args.push(text(item))", "}"];
      case "ints":
        return ["for item in " + name + " {", "  args.push(int(item))", "}"];
      case "text_pairs":
        return [
          "for pair in " + name + " {",
          "  args.push(text(pair.0))",
          "  args.push(text(pair.1))",
          "}",
        ];
      case "zadds":
        return [
          "for pair in " + name + " {",
          "  args.push(float(pair.0))",
          "  args.push(text(pair.1))",
          "}",
        ];
      default:
        throw new Error("unsupported repeat kind: " + kind);
    }
  };

const { input, output, check } = parseGenArgs(
    "tool/valkey_commands.json",
    "cfvk/cmd_generated.mbt",
    "Usage: bun tool/gen_valkey.mjs [--input file] [--output file] [--check]",
  ),
  data = JSON.parse(readFileSync(input, "utf8"));

if (!Array.isArray(data.commands)) throw new Error("spec must contain commands array");
const seen = new Set(),
  command_li = [...data.commands].sort((a, b) => a.name.localeCompare(b.name));
for (const command of command_li) {
  if (!command.name || command.name.constructor !== String) throw new Error("missing command name");
  if (seen.has(command.name)) throw new Error("duplicate command: " + command.name);
  seen.add(command.name);
  if (!Array.isArray(command.args) || command.args.length === 0) {
    throw new Error("command " + command.name + " needs args");
  }
}

const out_li = [
  "// GEN BY tool/gen_valkey.mjs , DON'T EDIT",
  "// source: " + specRelPath(input),
  "",
  "///|",
  "/// Generated Valkey command name tokens.",
  "pub let command_names : Array[(String, String)] = [",
];
for (const command of command_li) {
  out_li.push('  ("' + constName(command.name) + '", "' + command.name + '"),');
}
out_li.push("]", "");

for (const command of command_li) {
  const param_li = [],
    body_li = [];
  for (const token of command.args) {
    if (token?.constructor === String) {
      body_li.push("  args.push(text(" + JSON.stringify(token) + "))");
    } else if (token && typeof token === "object" && token.p?.constructor === String) {
      if (!param_li.includes(token.p)) param_li.push(token.p);
      body_li.push("  args.push(" + emitArg(token.kind, token.p) + ")");
    } else {
      throw new Error("invalid arg token in " + command.name);
    }
  }
  const fn_name = "args_" + camel(command.name);
  if (command.repeat) {
    const repeat = command.repeat;
    if (!repeat || repeat.p?.constructor !== String || repeat.kind?.constructor !== String) {
      throw new Error("invalid repeat in " + command.name);
    }
    if (!param_li.includes(repeat.p)) param_li.push(repeat.p);
    for (const line of emitPush(repeat.kind, repeat.p)) {
      body_li.push("  " + line);
    }
  }
  const signature_li = [];
  for (const param of param_li) {
    const token = [...command.args, command.repeat].find((item) => item && item.p === param),
      type =
        command.repeat && command.repeat.p === param
          ? repeatType(token.kind)
          : scalarType(token.kind);
    signature_li.push(param + " : " + type);
  }
  out_li.push(
    "///|",
    "pub fn " + fn_name + "(" + signature_li.join(", ") + ") -> Array[Arg] {",
    "  let args : Array[Arg] = []",
    ...body_li,
    "  args",
    "}",
    "",
    "///|",
    "pub const " + constName(command.name) + " : String = " + JSON.stringify(command.name),
    "",
  );
}

writeOrCheck(
  output,
  out_li.join("\n").trimEnd() + "\n",
  check,
  "valkey generated code",
  command_li.length + " commands",
);
