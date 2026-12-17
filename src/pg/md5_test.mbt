///|
test "md5 vectors" {
  assert_eq(@pg.md5_hex(b""), "d41d8cd98f00b204e9800998ecf8427e")
  assert_eq(@pg.md5_hex(b"a"), "0cc175b9c0f1b6a831c399e269772661")
  assert_eq(@pg.md5_hex(b"abc"), "900150983cd24fb0d6963f7d28e17f72")
  assert_eq(@pg.md5_hex(b"message digest"), "f96b697d7cb7938d525a2f31aaf161d0")
  assert_eq(
    @pg.md5_hex(b"The quick brown fox jumps over the lazy dog"),
    "9e107d9d372bb6826bd81d3542a419d6",
  )
}

///|
test "hex roundtrip" {
  let data = Bytes::makei(256, i => i.to_byte())
  let text = @pg.hex_encode(data)
  assert_eq(text.length(), 512)
  let back = @pg.hex_decode(text)
  assert_eq(back.length(), 256)
  assert_eq(back[255].to_int(), 255)
}
