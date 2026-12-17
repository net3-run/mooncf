///|
test "hex roundtrip" {
  let data = Bytes::makei(256, i => i.to_byte())
  let text = @codec.hex_encode(data)
  assert_eq(text.length(), 512)
  let back = @codec.hex_decode(text)
  assert_eq(back.length(), 256)
  assert_eq(back[255].to_int(), 255)
}
