import { expect, test } from "bun:test";
import { bytesToChars, charsToBytes } from "../src/worker/bytes.js";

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

test("empty bytes roundtrip", () => {
  expect(bytesToChars(new Uint8Array(0))).toBe("");
  expect(charsToBytes("").length).toBe(0);
});
