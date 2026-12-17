///|
test "password message frame" {
  assert_eq(@cfpg.password_message("secret"), b"p\x00\x00\x00\x0bsecret\x00")
}

///|
test "md5 password message frame" {
  let salt = b"\x01\x02\x03\x04"
  let inner = @crypto.md5_hex(b"secretuser")
  let buf = @buffer.Buffer()
  buf.write_bytesview(@utf8.encode(inner))
  buf.write_bytesview(salt)
  let expected_outer = @crypto.md5_hex(buf.to_bytes())
  let expected = @utf8.encode("md5" + expected_outer + "\u{0}")
  let frame = @cfpg.md5_password_message("secret", "user", salt)
  assert_eq(frame[0], b'p')
  assert_eq(frame[5:frame.length()], expected)
}

///|
test "sasl initial response frame" {
  let frame = @cfpg.sasl_initial_response("n,,n=,r=abc")
  // p + len + "SCRAM-SHA-256\0" + int32(12) + "n,,n=,r=abc"
  assert_eq(frame[0], b'p')
  assert_eq(frame[5], b'S')
  assert_eq(frame.length(), 5 + 13 + 1 + 4 + 11)
  assert_eq(frame[5 + 13], b'\x00')
  assert_eq(frame[5 + 14 + 3].to_int(), 11)
}
