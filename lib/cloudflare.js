import { homedir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const API = "https://api.cloudflare.com/client/v4";

export const COMPAT_DATE = "2026-12-01",
  CF_CONFIG = process.env.CF_CONFIG || join(homedir(), ".config", "token", "cf.js"),
  cloudflare = async () => {
    const { CF_TOKEN, CF_ID } = await import(pathToFileURL(CF_CONFIG).href),
      call = async (path, init = {}) => {
        const response = await fetch(API + path, {
            ...init,
            headers: {
              Authorization: "Bearer " + CF_TOKEN,
              ...(init.headers || {}),
            },
          }),
          data = await response.json();
        if (!data.success) {
          throw new Error("Cloudflare API failed: " + JSON.stringify(data.errors));
        }
        return data.result;
      },
      scriptPath = (name) => "/accounts/" + CF_ID + "/workers/scripts/" + name,
      upload = async (name, main_module, files, binding_li = []) => {
        const metadata = {
            main_module,
            compatibility_date: COMPAT_DATE,
            compatibility_flags: ["wasm_esm_integration_builtins"],
            bindings: binding_li,
          },
          form = new FormData();
        form.set("metadata", JSON.stringify(metadata));
        for (const [filename, content] of Object.entries(files)) {
          const type = filename.endsWith(".wasm")
            ? "application/wasm"
            : "application/javascript+module";
          form.set(filename, new Blob([content], { type }), filename);
        }
        return await call(scriptPath(name), {
          method: "PUT",
          body: form,
        });
      },
      enableSubdomain = async (name) => {
        await call(scriptPath(name) + "/subdomain", {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ enabled: true }),
        });
      },
      workersDevBase = async (name) => {
        const subdomain = await call("/accounts/" + CF_ID + "/workers/subdomain");
        return "https://" + name + "." + subdomain.subdomain + ".workers.dev";
      };
    return { upload, enableSubdomain, workersDevBase };
  };
