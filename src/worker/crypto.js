// WebCrypto bridge for PostgreSQL SCRAM-SHA-256. MoonBit passes binary
// strings (one byte per UTF-16 code unit), matching src/worker/bytes.js.

import { bytesToChars, charsToBytes } from "./bytes.js";

const HASH_ALGO = "SHA-256",
  PBKDF2_BITS = 256,
  SPACE_RE = /[\u00a0\u1680\u2000-\u200b\u202f\u205f\u3000]/g,
  STRIP_RE = /[\u00ad\u1806\u2060\ufeff]|\u034f|[\u180b-\u180d]|[\u200c-\u200d]|[\ufe00-\ufe0f]/g,
  fromBuffer = (buffer) => bytesToChars(new Uint8Array(buffer)),
  importRawKey = (chars, algo, usage_li) =>
    crypto.subtle.importKey("raw", charsToBytes(chars), algo, false, usage_li);

export const cryptoRandom = (length) => {
    const bytes = new Uint8Array(Number(length));
    crypto.getRandomValues(bytes);
    return bytesToChars(bytes);
  },
  cryptoSha256 = async (chars) => fromBuffer(await crypto.subtle.digest(HASH_ALGO, charsToBytes(chars))),
  cryptoHmacSha256 = async (key_chars, data_chars) => {
    const key = await importRawKey(key_chars, { name: "HMAC", hash: HASH_ALGO }, ["sign"]);
    return fromBuffer(await crypto.subtle.sign("HMAC", key, charsToBytes(data_chars)));
  },
  cryptoPbkdf2Sha256 = async (password_chars, salt_chars, iterations) => {
    const key = await importRawKey(password_chars, "PBKDF2", ["deriveBits"]),
      bits = await crypto.subtle.deriveBits(
        {
          name: "PBKDF2",
          hash: HASH_ALGO,
          salt: charsToBytes(salt_chars),
          iterations: Number(iterations),
        },
        key,
        PBKDF2_BITS,
      );
    return fromBuffer(bits);
  },
  cryptoNormalize = (text) =>
    String(text).replaceAll(SPACE_RE, " ").replaceAll(STRIP_RE, "").normalize("NFKC");
