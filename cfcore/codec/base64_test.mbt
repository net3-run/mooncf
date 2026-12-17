///|
test "base64 encode vectors" {
  assert_eq(@codec.base64_encode(b""), "")
  assert_eq(@codec.base64_encode(b"f"), "Zg==")
  assert_eq(@codec.base64_encode(b"fo"), "Zm8=")
  assert_eq(@codec.base64_encode(b"foo"), "Zm9v")
  assert_eq(@codec.base64_encode(b"foobar"), "Zm9vYmFy")
  assert_eq(@codec.base64_encode(b"biws"), "Yml3cw==")
}

///|
test "base64 decode roundtrip all byte values" {
  let data = Bytes::makei(256, i => i.to_byte())
  let encoded = @codec.base64_encode(data)
  let decoded = @codec.base64_decode(encoded)
  assert_eq(decoded.length(), 256)
  for i = 0; i < 256; i = i + 1 {
    assert_eq(decoded[i].to_int(), i)
  }
}

///|
test "base64 invalid input" {
  try {
    let _ = @codec.base64_decode("abc")
    fail("expected error")
  } catch {
    @codec.CodecError(_) => ()
    _ => fail("unexpected error type")
  }
}
