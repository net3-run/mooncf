import { existsSync } from "node:fs";
import { join } from "node:path";
import { STATUS_OK, waitFor } from "./check.js";

const READY_ATTEMPTS = 100,
  READY_DELAY_MS = 100,
  platformKey = () =>
    process.platform === "win32"
      ? "windows-64"
      : process.platform + "-" + (process.arch === "x64" ? "64" : process.arch);

export const ROOT = join(import.meta.dirname, ".."),
  DEFAULT_BASE = process.env.MOONCF_BASE ?? "http://127.0.0.1:8787",
  workerdPath = () => {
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
  },
  run = async (cmd, arg_li) => {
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
  },
  capture = async (cmd, arg_li) => {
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
  },
  canConnect = async (host, port) => {
    try {
      const socket = await Bun.connect({
        hostname: host,
        port,
        socket: {
          data() {},
          open() {},
          error() {},
          connectError() {},
        },
      });
      socket.end();
      return true;
    } catch {
      return false;
    }
  },
  isWorkerdReady = async (base = DEFAULT_BASE) => {
    try {
      const response = await fetch(base + "/");
      return response.status === STATUS_OK;
    } catch {
      return false;
    }
  },
  withWorkerd = async (fn, base = DEFAULT_BASE, reuse = true) => {
    if (reuse && (await isWorkerdReady(base))) {
      return await fn(base);
    }
    const proc = Bun.spawn([workerdPath(), "serve", "workerd.capnp"], {
      cwd: ROOT,
      stdout: "inherit",
      stderr: "inherit",
    });
    try {
      const ok = await waitFor(() => isWorkerdReady(base), READY_ATTEMPTS, READY_DELAY_MS);
      if (!ok) throw new Error("workerd did not become ready on " + base);
      return await fn(base);
    } finally {
      proc.kill();
      await proc.exited;
    }
  };
