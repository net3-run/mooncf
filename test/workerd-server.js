import { waitFor } from "../lib/check.js";
import { ROOT, workerdPath } from "../lib/workerd.js";

export const BASE = process.env.MOONCF_BASE ?? "http://127.0.0.1:8787";

export const withWorkerd = async (fn) => {
  let proc;
  const ready = await waitFor(async () => {
    try {
      const response = await fetch(BASE + "/");
      return response.status === 200;
    } catch {
      return false;
    }
  }, 1, 1);
  if (!ready) {
    proc = Bun.spawn([workerdPath(), "serve", "workerd.capnp"], {
      cwd: ROOT,
      stdout: "inherit",
      stderr: "inherit",
    });
  }
  try {
    if (proc) {
      const ok = await waitFor(async () => {
        try {
          return (await fetch(BASE + "/")).status === 200;
        } catch {
          return false;
        }
      }, 60, 100);
      if (!ok) throw new Error("workerd did not become ready at " + BASE);
    }
    return await fn(BASE);
  } finally {
    if (proc) {
      proc.kill();
      await proc.exited;
    }
  }
};

export const requestJson = async (base, path) => {
  const response = await fetch(base + path);
  const body = await response.json();
  if (response.status !== 200) {
    throw new Error("HTTP " + response.status + " " + JSON.stringify(body));
  }
  return body;
};

export const assert = (condition, message) => {
  if (!condition) throw new Error(message);
};

export const assertIncludes = (actual, expected, label) => {
  if (!actual.includes(expected)) {
    throw new Error(label + " expected to include " + JSON.stringify(expected) + ", got " + JSON.stringify(actual));
  }
};

export const finish = (name, error_li) => {
  if (error_li.length > 0) {
    for (const error of error_li) console.error("FAIL " + name + ": " + error);
    process.exit(1);
  }
  console.log("PASS " + name);
};
