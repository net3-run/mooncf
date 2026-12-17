// Long-lived TCP socket bridge for MoonBit wasm-gc on Cloudflare Workers.
// Async operations are wrapped with WebAssembly.Suspending in wasm.js so
// MoonBit sees synchronous calls that suspend and resume via JSPI.

import { connect } from "cloudflare:sockets";
import { bytesToChars, charsToBytes } from "./bytes.js";

const MAX_READ_BYTES = 16 * 1024 * 1024,
  MIN_PORT = 1,
  MAX_PORT = 65535,
  TLS_OFF = 0,
  TLS_MODE_LI = ["off", "on", "starttls"],
  OK = 0,
  ERR = -1,
  failError = (handle, error) => {
    handle.error = String(error?.message ?? error);
    return handle;
  },
  failCode = (handle, error) => {
    failError(handle, error);
    return ERR;
  },
  withTimeout = async (promise, ms, label) => {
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
  },
  serialize = (handle, key, fn) => {
    const prev = handle[key],
      run = (async () => {
        await prev;
        return await fn();
      })();
    handle[key] = (async () => {
      try {
        await run;
      } catch {}
    })();
    return run;
  },
  releaseStream = (stream) => {
    if (!stream) return;
    try {
      stream.releaseLock();
    } catch {}
  },
  ensureReader = (handle) => (handle.reader ??= handle.socket.readable.getReader()),
  ensureWriter = (handle) => (handle.writer ??= handle.socket.writable.getWriter()),
  resetStreams = (handle) => {
    releaseStream(handle.reader);
    releaseStream(handle.writer);
    handle.reader = undefined;
    handle.writer = undefined;
  };

export const socketConnect = async (host, port, mode, timeout_ms) => {
    const handle = {
      host,
      port,
      mode,
      timeout_ms: Number(timeout_ms) || 0,
      socket: undefined,
      reader: undefined,
      writer: undefined,
      read_lock: Promise.resolve(),
      write_lock: Promise.resolve(),
      error: "",
      closed: false,
    };
    if (
      host?.constructor !== String ||
      !host.length ||
      !Number.isInteger(port) ||
      port < MIN_PORT ||
      port > MAX_PORT
    ) {
      return failError(handle, new Error("invalid socket address " + host + ":" + port));
    }
    const secure_transport = TLS_MODE_LI[mode] ?? TLS_MODE_LI[TLS_OFF];
    try {
      handle.socket = connect({ hostname: host, port }, { secureTransport: secure_transport });
      await withTimeout(handle.socket.opened, handle.timeout_ms, "connect");
    } catch (error) {
      return failError(handle, error);
    }
    return handle;
  },
  socketWrite = (handle, chars) =>
    serialize(handle, "write_lock", async () => {
      if (handle.closed) return failCode(handle, new Error("socket closed"));
      try {
        const bytes = charsToBytes(chars),
          writer = ensureWriter(handle);
        await withTimeout(writer.write(bytes), handle.timeout_ms, "write");
        handle.error = "";
        return bytes.length;
      } catch (error) {
        return failCode(handle, error);
      }
    }),
  socketRead = (handle) =>
    serialize(handle, "read_lock", async () => {
      if (handle.closed) return "";
      try {
        const reader = ensureReader(handle);
        while (true) {
          const { value, done } = await withTimeout(reader.read(), handle.timeout_ms, "read");
          if (done) {
            handle.closed = true;
            handle.error = "";
            return "";
          }
          if (!value || value.byteLength === 0) continue;
          handle.error = "";
          const bytes =
            value.byteLength <= MAX_READ_BYTES ? value : value.subarray(0, MAX_READ_BYTES);
          return bytesToChars(bytes);
        }
      } catch (error) {
        failError(handle, error);
        return "";
      }
    }),
  socketStartTls = async (handle) => {
    if (handle.closed) return failCode(handle, new Error("socket closed"));
    try {
      resetStreams(handle);
      handle.socket = handle.socket.startTls();
      await withTimeout(handle.socket.opened, handle.timeout_ms, "startTls");
      handle.error = "";
      return OK;
    } catch (error) {
      return failCode(handle, error);
    }
  },
  socketClose = (handle) => {
    if (handle.closed && !handle.socket) return;
    handle.closed = true;
    resetStreams(handle);
    try {
      handle.socket?.close();
    } catch {}
  },
  socketSetTimeout = (handle, timeout_ms) => {
    handle.timeout_ms = Number(timeout_ms) || 0;
  },
  socketError = (handle) => handle.error ?? "";
