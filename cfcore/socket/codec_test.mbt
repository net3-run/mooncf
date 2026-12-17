///|
test "latin1 roundtrip all byte values" {
  let bytes = Bytes::makei(256, i => i.to_byte())
  let str = @socket.bytes_to_latin1(bytes)
  assert_eq(str.length(), 256)
  let back = @socket.latin1_to_bytes(str)
  assert_eq(back.length(), 256)
  for i = 0; i < 256; i = i + 1 {
    assert_eq(back[i].to_int(), i)
  }
}

///|
test "latin1 empty and embedded nul" {
  let empty = @socket.bytes_to_latin1(b"")
  assert_eq(empty, "")
  let data = b"a\x00b\xff"
  let str = @socket.bytes_to_latin1(data)
  assert_eq(str.length(), 4)
  let back = @socket.latin1_to_bytes(str)
  assert_eq(back, data)
}

///|
test "tls mode int roundtrip" {
  assert_eq(@socket.TlsMode::from_int(0), @socket.TlsMode::Off)
  assert_eq(@socket.TlsMode::from_int(1), @socket.TlsMode::On)
  assert_eq(@socket.TlsMode::from_int(2), @socket.TlsMode::StartTls)
  assert_eq(@socket.TlsMode::from_int(99), @socket.TlsMode::Off)
  assert_eq(@socket.TlsMode::On.to_int(), 1)
  assert_eq(@socket.TlsMode::StartTls.to_int(), 2)
}
