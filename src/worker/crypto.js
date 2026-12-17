// WebCrypto bridge for PostgreSQL SCRAM-SHA-256. MoonBit passes binary
// strings (one byte per UTF-16 code unit), matching src/worker/bytes.js.

import { bytesToChars, charsToBytes } from "./bytes.js";

const toBytes = charsToBytes;
const fromBytes = (buffer) => bytesToChars(new Uint8Array(buffer));

export const cryptoRandom = (length) => {
  const bytes = new Uint8Array(Number(length));
  crypto.getRandomValues(bytes);
  return bytesToChars(bytes);
};

export const cryptoSha256 = async (chars) => {
  const digest = await crypto.subtle.digest("SHA-256", toBytes(chars));
  return fromBytes(digest);
};

export const cryptoHmacSha256 = async (keyChars, dataChars) => {
  const key = await crypto.subtle.importKey(
    "raw",
    toBytes(keyChars),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, toBytes(dataChars));
  return fromBytes(signature);
};

export const cryptoPbkdf2Sha256 = async (passwordChars, saltChars, iterations) => {
  const key = await crypto.subtle.importKey(
    "raw",
    toBytes(passwordChars),
    "PBKDF2",
    false,
    ["deriveBits"],
  );
  const bits = await crypto.subtle.deriveBits(
    {
      name: "PBKDF2",
      hash: "SHA-256",
      salt: toBytes(saltChars),
      iterations: Number(iterations),
    },
    key,
    256,
  );
  return fromBytes(bits);
};

export const cryptoNormalize = (text) =>
  String(text)
    .replaceAll(/[\u00a0\u1680\u2000-\u200b\u202f\u205f\u3000]/g, " ")
    .replaceAll(
      /[\u00ad\u1806\u2060\ufeff]|\u034f|[\u180b-\u180d]|[\u200c-\u200d]|[\ufe00-\ufe0f]/g,
      "",
    )
    .normalize("NFKC");
