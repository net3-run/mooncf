///|
test "hex roundtrip" {
  let data = Bytes::makei(256, i => i.to_byte())
  let text = @codec.hex_encode(data)
  assert_eq(text.length(), 512)
  let back = @codec.hex_decode(text)
  assert_eq(back.length(), 256)
  assert_eq(back[255].to_int(), 255)
}

///|
test "hex invalid input" {
  for bad in ["zzzz", "abc"] {
    try {
      let _ = @codec.hex_decode(bad)
      fail("expected hex decode failure for \{bad}")
    } catch {
      @codec.CodecError(_) => ()
      _ => fail("unexpected error type")
    }
  }
}
