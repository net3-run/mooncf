import { test, expect } from "bun:test";
import { bytesToChars, charsToBytes, concatBytes } from "../src/worker/bytes.js";

test("binary string roundtrip preserves all byte values", () => {
  const input = new Uint8Array(256);
  for (let i = 0; i < 256; ++i) input[i] = i;
  const chars = bytesToChars(input);
  expect(chars.length).toBe(256);
  expect(Array.from(charsToBytes(chars))).toEqual(Array.from(input));
});

test("binary string handles long payloads across chunks", () => {
  const input = new Uint8Array(200000);
  for (let i = 0; i < input.length; ++i) input[i] = (i * 31) & 0xff;
  const chars = bytesToChars(input);
  const output = charsToBytes(chars);
  expect(output.length).toBe(input.length);
  expect(output[0]).toBe(input[0]);
  expect(output[199999]).toBe(input[199999]);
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
