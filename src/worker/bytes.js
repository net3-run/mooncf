// Binary-safe bridge between Uint8Array and a JS string with one byte per
// UTF-16 code unit. MoonBit wasm-gc sees these strings through JS String
// Builtins without UTF-8 encode/decode.

const CHUNK_SIZE = 0x8000,
  MAX_BYTE = 0xff;

export const charsToBytes = (chars) => {
    if (chars?.constructor !== String) {
      throw new TypeError("expected binary string");
    }
    const length = chars.length,
      out = new Uint8Array(length);
    for (let i = 0; i < length; ++i) {
      const code = chars.charCodeAt(i);
      if (code > MAX_BYTE) {
        throw new RangeError("binary string contains non-byte code unit: " + code);
      }
      out[i] = code;
    }
    return out;
  },
  bytesToChars = (bytes) => {
    const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes),
      length = view.length;
    if (length === 0) return "";
    const part_li = [];
    for (let offset = 0; offset < length; offset += CHUNK_SIZE) {
      const end = Math.min(offset + CHUNK_SIZE, length);
      part_li.push(String.fromCharCode.apply(null, view.subarray(offset, end)));
    }
    return part_li.length === 1 ? part_li[0] : part_li.join("");
  },
  concatBytes = (chunk_li) => {
    let total = 0;
    for (const chunk of chunk_li) total += chunk.length;
    const out = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunk_li) {
      out.set(chunk, offset);
      offset += chunk.length;
    }
    return out;
  };
