import { existsSync } from "node:fs";
import { join } from "node:path";

export const ROOT = join(import.meta.dirname, "..");

const platformKey = () =>
  process.platform === "win32"
    ? "windows-64"
    : process.platform + "-" + (process.arch === "x64" ? "64" : process.arch);

export const workerdPath = () => {
  if (process.env.WORKERD) return process.env.WORKERD;
  const local = join(
    ROOT,
    "node_modules",
    "@cloudflare",
    "workerd-" + platformKey(),
    "bin",
    process.platform === "win32" ? "workerd.exe" : "workerd",
  );
  if (existsSync(local)) return local;
  const which = Bun.which("workerd");
  if (which) return which;
  throw new Error("workerd binary not found; run `bun install` or set WORKERD");
};

export const run = async (cmd, arg_li) => {
  const proc = Bun.spawn([cmd, ...arg_li], {
      cwd: ROOT,
      stdout: "inherit",
      stderr: "inherit",
    }),
    exit_code = await proc.exited;
  if (exit_code !== 0) {
    throw new Error(cmd + " exited with code " + exit_code);
  }
  return exit_code;
};

export const capture = async (cmd, arg_li) => {
  const proc = Bun.spawn([cmd, ...arg_li], {
      cwd: ROOT,
      stdout: "pipe",
      stderr: "pipe",
    }),
    [stdout, stderr, exit_code] = await Promise.all([
      new Response(proc.stdout).text(),
      new Response(proc.stderr).text(),
      proc.exited,
    ]);
  return { stdout, stderr, exit_code };
};
