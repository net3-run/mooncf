import { connect } from "cloudflare:sockets";

const ENCODER = new TextEncoder(),
  DECODER = new TextDecoder(),
  MAX_BYTES = 65536;

export const tcpExchange = async (host, port, request) => {
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error("invalid TCP port: " + port);
  }
  const socket = connect({ hostname: host, port }, { secureTransport: "off" });
  try {
    await socket.opened;
    const writer = socket.writable.getWriter();
    await writer.write(ENCODER.encode(request));

    const reader = socket.readable.getReader(),
      chunk_li = [];
    let total = 0;
    while (total < MAX_BYTES) {
      const { value, done } = await reader.read();
      if (done) break;
      if (!value || value.byteLength === 0) continue;
      chunk_li.push(value);
      total += value.byteLength;
    }
    reader.releaseLock();

    const merged = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunk_li) {
      merged.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return DECODER.decode(merged);
  } finally {
    socket.close();
  }
};
