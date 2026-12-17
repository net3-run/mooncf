// Long-lived TCP socket bridge for MoonBit wasm-gc on Cloudflare Workers.
// Every async operation is wrapped with WebAssembly.Suspending on the wasm.js
// side; MoonBit sees synchronous functions that may suspend through JSPI.

import { connect } from "cloudflare:sockets";
import { bytesToChars, charsToBytes, concatBytes } from "./bytes.js";

const MAX_READ_BYTES = 16 * 1024 * 1024;

const fail = (handle, error) => {
  handle.error = String(error?.message ?? error);
  return handle;
};

const withTimeout = async (promise, ms, label) => {
  if (!ms || ms <= 0) return await promise;
  let timer;
  try {
    return await Promise.race([
      promise,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error(label + " timeout after " + ms + "ms")), ms);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
};

const serialize = (handle, key, fn) => {
  const previous = handle[key];
  const run = previous.then(fn, fn);
  handle[key] = run.then(
    () => undefined,
    () => undefined,
  );
  return run;
};

const ensureReader = (handle) => {
  if (!handle.reader) handle.reader = handle.socket.readable.getReader();
  return handle.reader;
};

const ensureWriter = (handle) => {
  if (!handle.writer) handle.writer = handle.socket.writable.getWriter();
  return handle.writer;
};

const resetStreams = (handle) => {
  if (handle.reader) {
    try {
      handle.reader.releaseLock();
    } catch {}
    handle.reader = undefined;
  }
  if (handle.writer) {
    try {
      handle.writer.releaseLock();
    } catch {}
    handle.writer = undefined;
  }
};

export const socketConnect = async (host, port, mode, timeoutMs) => {
  const handle = {
    host,
    port,
    mode,
    timeoutMs: Number(timeoutMs) || 0,
    socket: undefined,
    reader: undefined,
    writer: undefined,
    readLock: Promise.resolve(),
    writeLock: Promise.resolve(),
    error: "",
    closed: false,
  };
  if (typeof host !== "string" || !host.length || !Number.isInteger(port) || port < 1 || port > 65535) {
    return fail(handle, new Error("invalid socket address " + host + ":" + port));
  }
  const secureTransport = mode === 1 ? "on" : mode === 2 ? "starttls" : "off";
  try {
    handle.socket = connect({ hostname: host, port }, { secureTransport });
    await withTimeout(handle.socket.opened, handle.timeoutMs, "connect");
  } catch (error) {
    return fail(handle, error);
  }
  return handle;
};

export const socketWrite = (handle, chars) =>
  serialize(handle, "writeLock", async () => {
    if (handle.closed) return fail(handle, new Error("socket closed"));
    try {
      const bytes = charsToBytes(chars);
      const writer = ensureWriter(handle);
      await withTimeout(writer.write(bytes), handle.timeoutMs, "write");
      handle.error = "";
      return bytes.length;
    } catch (error) {
      fail(handle, error);
      return -1;
    }
  });

export const socketRead = (handle) =>
  serialize(handle, "readLock", async () => {
    if (handle.closed) return "";
    try {
      const reader = ensureReader(handle);
      while (true) {
        const { value, done } = await withTimeout(reader.read(), handle.timeoutMs, "read");
        if (done) {
          handle.closed = true;
          handle.error = "";
          return "";
        }
        if (!value || value.byteLength === 0) continue;
        handle.error = "";
        const bytes =
          value.byteLength <= MAX_READ_BYTES ? value : concatBytes([value.subarray(0, MAX_READ_BYTES)]);
        return bytesToChars(bytes);
      }
    } catch (error) {
      fail(handle, error);
      return "";
    }
  });

export const socketStartTls = async (handle) => {
  if (handle.closed) return fail(handle, new Error("socket closed"));
  try {
    resetStreams(handle);
    handle.socket = handle.socket.startTls();
    await withTimeout(handle.socket.opened, handle.timeoutMs, "startTls");
    handle.error = "";
    return 0;
  } catch (error) {
    fail(handle, error);
    return -1;
  }
};

export const socketClose = (handle) => {
  if (handle.closed && !handle.socket) return;
  handle.closed = true;
  try {
    if (handle.reader) handle.reader.releaseLock();
  } catch {}
  try {
    if (handle.writer) handle.writer.releaseLock();
  } catch {}
  try {
    handle.socket?.close();
  } catch {}
  handle.reader = undefined;
  handle.writer = undefined;
};

export const socketSetTimeout = (handle, timeoutMs) => {
  handle.timeoutMs = Number(timeoutMs) || 0;
};

export const socketError = (handle) => handle.error ?? "";
