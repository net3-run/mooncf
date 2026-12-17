import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export const ROOT = join(import.meta.dirname, ".."),
  parseGenArgs = (default_input, default_output, usage) => {
    const arg_li = process.argv.slice(2);
    let input = join(ROOT, default_input),
      output = join(ROOT, default_output),
      check = false;
    for (let i = 0; i < arg_li.length; ++i) {
      const arg = arg_li[i];
      if (arg === "--input") input = arg_li[++i];
      else if (arg === "--output") output = arg_li[++i];
      else if (arg === "--check") check = true;
      else if (arg === "--help" || arg === "-h") {
        console.log(usage);
        process.exit(0);
      } else {
        throw new Error("unknown argument: " + arg);
      }
    }
    return { input, output, check };
  },
  specRelPath = (input) => (input.startsWith(ROOT) ? input.slice(ROOT.length + 1) : input),
  writeOrCheck = (output, content, check, label, summary) => {
    if (!check) {
      writeFileSync(output, content);
      console.log("generated " + output + " (" + summary + ")");
      return;
    }
    if (!existsSync(output)) {
      console.error("generated file missing: " + output);
      process.exit(1);
    }
    if (readFileSync(output, "utf8") !== content) {
      console.error("generated file is out of date: " + output);
      process.exit(1);
    }
    console.log(label + " is up to date (" + summary + ")");
  };
