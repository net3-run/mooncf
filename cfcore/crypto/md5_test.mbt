///|
test "md5 vectors" {
  assert_eq(@crypto.md5_hex(b""), "d41d8cd98f00b204e9800998ecf8427e")
  assert_eq(@crypto.md5_hex(b"a"), "0cc175b9c0f1b6a831c399e269772661")
  assert_eq(@crypto.md5_hex(b"abc"), "900150983cd24fb0d6963f7d28e17f72")
  assert_eq(
    @crypto.md5_hex(b"message digest"),
    "f96b697d7cb7938d525a2f31aaf161d0",
  )
  assert_eq(
    @crypto.md5_hex(b"The quick brown fox jumps over the lazy dog"),
    "9e107d9d372bb6826bd81d3542a419d6",
  )
}
