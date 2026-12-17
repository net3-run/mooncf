import { existsSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { ROOT } from "./workerd.js";

const ENV_NAME_RE = /^[A-Za-z_][A-Za-z0-9_]*$/,
  SECRET_RE = /(?:^|_)(?:PASS|PASSWORD|TOKEN|SECRET|KEY)(?:$|_)/i;

export const CONF_DIR = process.env.MOONCF_CONF_DIR ?? join(ROOT, "conf"),
  loadConfModule = async (stage, name) => {
    const file = join(CONF_DIR, stage, name + ".js");
    if (!existsSync(file)) {
      throw new Error(
        "missing " + file + "; run ./init.sh or copy conf.example/ to conf/",
      );
    }
    return await import(pathToFileURL(file).href);
  },
  loadWorkerName = async (stage = "cf") => {
    const mod = await loadConfModule(stage, "CF"),
      value =
        mod.CF_NAME ??
        mod.WORKER_NAME ??
        (typeof mod.default === "string" ? mod.default : undefined);
    if (typeof value !== "string" || !value.trim()) {
      throw new Error(CONF_DIR + "/" + stage + "/CF.js must export const CF_NAME");
    }
    return value.trim();
  },
  loadStageEnv = async (stage = "cf", names = ["PG", "VALKEY"]) => {
    const env = {};
    for (const name of names) {
      const mod = await loadConfModule(stage, name),
        source =
          mod.default && typeof mod.default === "object" && !Array.isArray(mod.default)
            ? mod.default
            : mod;
      for (const [key, raw] of Object.entries(source)) {
        if (key === "default" || typeof raw === "function") continue;
        if (!ENV_NAME_RE.test(key)) {
          throw new Error("invalid env variable name: " + key);
        }
        if (raw === undefined || raw === null) continue;
        if (typeof raw !== "string" && typeof raw !== "number" && typeof raw !== "boolean") {
          throw new Error(name + ".js export " + key + " must be a string, number or boolean");
        }
        env[key] = String(raw);
      }
    }
    return env;
  },
  envBindings = (env) =>
    Object.entries(env).map(([name, value]) => ({
      type: SECRET_RE.test(name) ? "secret_text" : "plain_text",
      name,
      text: String(value),
    })),
  capnpText = (value) => JSON.stringify(String(value));
