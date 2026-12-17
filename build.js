#!/usr/bin/env -S bun
import { buildWasm, kb } from "./lib/build.js";
import { errorMessage } from "./lib/check.js";

try {
  const result = await buildWasm();
  console.log("moon build --target wasm-gc --release: " + result.summary);
  console.log("optimized artifact: " + result.output);
  console.log("optimized size: " + kb(result.after));
  console.log("brotli size: " + kb(result.br));
} catch (error) {
  console.error(errorMessage(error));
  process.exit(1);
}
