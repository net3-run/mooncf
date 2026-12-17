import { join } from "node:path";
import { brotliCompressSync, constants as zlib } from "node:zlib";
import { capture, ROOT } from "./workerd.js";

export const RELEASE_WASM = "_build/wasm-gc/release/build/src/src.wasm",
  OPTIMIZED_WASM = "_build/mooncf.wasm",
  kb = (bytes) => (bytes / 1024).toFixed(1) + " KB";

const MOON = process.env.MOON ?? "moon",
  OPT_FLAGS = [
    "--enable-gc",
    "--enable-reference-types",
    "--enable-multivalue",
    "--enable-bulk-memory",
    "--enable-nontrapping-float-to-int",
    "--enable-sign-ext",
    "-O4",
    "--converge",
    "--strip-debug",
    "--strip-producers",
    "--strip-target-features",
  ];

export const resolveWasmOpt = () => {
  const found = process.env.WASM_OPT || Bun.which("moon-wasm-opt") || Bun.which("wasm-opt");
  if (!found) {
    throw new Error(
      "wasm-opt not found: use the MoonBit toolchain (moon-wasm-opt), install binaryen, or set WASM_OPT",
    );
  }
  return found;
};

export const buildWasm = async () => {
  const moon = await capture(MOON, ["build", "--target", "wasm-gc", "--release"]);
  if (moon.exit_code !== 0) {
    throw new Error("moon build failed:\n" + moon.stdout + moon.stderr);
  }
  const optimizer = resolveWasmOpt(),
    opt = await capture(optimizer, [RELEASE_WASM, ...OPT_FLAGS, "-o", OPTIMIZED_WASM]);
  if (opt.exit_code !== 0) {
    throw new Error("wasm-opt failed:\n" + opt.stdout + opt.stderr);
  }
  const optimized_bytes = await Bun.file(join(ROOT, OPTIMIZED_WASM)).bytes(),
    before = (await Bun.file(join(ROOT, RELEASE_WASM)).stat()).size,
    after = optimized_bytes.byteLength,
    br_bytes = brotliCompressSync(optimized_bytes, {
      params: {
        [zlib.BROTLI_PARAM_QUALITY]: zlib.BROTLI_MAX_QUALITY,
      },
    }),
    br = br_bytes.byteLength,
    saved = before - after,
    percent = ((saved / before) * 100).toFixed(1),
    summary =
      kb(before) +
      " -> " +
      kb(after) +
      " (saved " +
      kb(saved) +
      ", " +
      percent +
      "%), br=" +
      kb(br) +
      ", optimizer=" +
      optimizer;
  return { before, after, br, saved, optimizer, summary, output: OPTIMIZED_WASM };
};
