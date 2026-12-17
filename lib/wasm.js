import { join } from "node:path";
import { ROOT } from "./workerd.js";

export const inspectWasm = async (relative_path) => {
  const bytes = await Bun.file(join(ROOT, relative_path)).bytes(),
    module = new WebAssembly.Module(bytes),
    import_li = WebAssembly.Module.imports(module);
  return {
    size: bytes.byteLength,
    imports: import_li,
    js_string_imports: import_li
      .filter((item) => item.module === "wasm:js-string")
      .map((item) => item.name),
    string_constants: import_li.filter(
      (item) => item.module === "wasm:js/string-constants",
    ),
    exports: WebAssembly.Module.exports(module).map((item) => item.name),
  };
};
