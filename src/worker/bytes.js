// Binary-safe bridge between Uint8Array and a JS string with one byte per
// UTF-16 code unit. MoonBit wasm-gc sees these strings through JS String
// Builtins without UTF-8 encode/decode.

const CHUNK = 0x8000;

export const charsToBytes = (chars) => {
  if (typeof chars !== "string") {
    throw new TypeError("expected binary string");
  }
  const length = chars.length;
  const out = new Uint8Array(length);
  for (let i = 0; i < length; ++i) {
    const code = chars.charCodeAt(i);
    if (code > 0xff) {
      throw new RangeError("binary string contains non-byte code unit: " + code);
    }
    out[i] = code;
  }
  return out;
};

export const bytesToChars = (bytes) => {
  if (!(bytes instanceof Uint8Array)) {
    bytes = new Uint8Array(bytes);
  }
  const length = bytes.length;
  if (length === 0) return "";
  const parts = [];
  for (let offset = 0; offset < length; offset += CHUNK) {
    const end = Math.min(offset + CHUNK, length);
    parts.push(String.fromCharCode.apply(null, bytes.subarray(offset, end)));
  }
  return parts.length === 1 ? parts[0] : parts.join("");
};

export const concatBytes = (chunks) => {
  let total = 0;
  for (const chunk of chunks) total += chunk.length;
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.length;
  }
  return out;
};
