import { expect, test } from "bun:test";
import { bytesToChars, charsToBytes, concatBytes } from "../src/worker/bytes.js";

const BYTE_COUNT = 256,
  LONG_LEN = 200000,
  STRIDE = 31,
  BYTE_MASK = 0xff;

test("binary string roundtrip preserves all byte values", () => {
  const input = new Uint8Array(BYTE_COUNT);
  for (let i = 0; i < BYTE_COUNT; ++i) input[i] = i;
  const chars = bytesToChars(input);
  expect(chars.length).toBe(BYTE_COUNT);
  expect(Array.from(charsToBytes(chars))).toEqual(Array.from(input));
});

test("binary string handles long payloads across chunks", () => {
  const input = new Uint8Array(LONG_LEN);
  for (let i = 0; i < input.length; ++i) input[i] = (i * STRIDE) & BYTE_MASK;
  const chars = bytesToChars(input),
    output = charsToBytes(chars);
  expect(output.length).toBe(input.length);
  expect(output[0]).toBe(input[0]);
  expect(output[LONG_LEN - 1]).toBe(input[LONG_LEN - 1]);
});

test("empty and utf8 bytes roundtrip", () => {
  expect(bytesToChars(new Uint8Array(0))).toBe("");
  expect(charsToBytes("").length).toBe(0);
  const utf8 = new TextEncoder().encode("你好 👋");
  expect(charsToBytes(bytesToChars(utf8))).toEqual(utf8);
});

test("concatBytes merges chunks", () => {
  expect(Array.from(concatBytes([new Uint8Array([1, 2]), new Uint8Array([3])]))).toEqual([1, 2, 3]);
});
