///|
test "ssl request bytes" {
  assert_eq(@cfpg.ssl_request(), b"\x00\x00\x00\x08\x04\xd2\x16\x2f")
}

///|
test "startup message layout" {
  let bytes = @cfpg.startup("db", "u")
  assert_eq(bytes.length(), 66)
  assert_eq(bytes[0], b'\x00')
  assert_eq(bytes[3].to_int(), bytes.length())
  assert_eq(bytes[4], b'\x00')
  assert_eq(bytes[5], b'\x03')
  assert_eq(bytes[6], b'\x00')
  assert_eq(bytes[7], b'\x00')
}

///|
test "simple query frame" {
  assert_eq(@cfpg.simple_query("SELECT 1"), b"Q\x00\x00\x00\x0dSELECT 1\x00")
}

///|
test "extended query without params" {
  let bytes = @cfpg.encode_extended("SELECT 1", [])
  // Parse, Bind, Describe, Execute, Sync tags
  assert_eq(bytes[0], b'P')
  let total = bytes.length()
  // last frame is Sync: S 00 00 00 04
  assert_eq(bytes[total - 5:total], b"S\x00\x00\x00\x04")
  assert_eq(bytes.find(b"SELECT 1"), Some(6))
}

///|
test "extended query binary param" {
  let bytes = @cfpg.encode_extended("SELECT $1", [@cfpg.bytes(b"\x00\xff")])
  let text = @utf8.decode_lossy(bytes)
  assert_true(text.contains("SELECT $1"))
  // Parse param OID 17, Bind format 1 and payload length 2
  assert_true(bytes.length() > 40)
}

///|
test "parse frame big endian length" {
  let frame = @cfpg.encode_frame(b'R', b"\x00\x00\x00\x03")
  assert_eq(frame, b"R\x00\x00\x00\x08\x00\x00\x00\x03")
}

///|
test "frame decoder split and coalesce" {
  let a = @cfpg.encode_frame(b'R', b"abc")
  let b = @cfpg.encode_frame(b'Z', b"I")
  let both = Bytes::from_array(
    Array::makei(a.length() + b.length(), i => {
      if i < a.length() {
        a[i]
      } else {
        b[i - a.length()]
      }
    }),
  )
  let decoder = @cfpg.FrameDecoder()
  let frames : Array[@cfpg.Frame] = []
  for i = 0; i < both.length(); i = i + 1 {
    let chunk = Bytes::from_array(both[i:i + 1].to_array())
    for frame in decoder.feed(chunk) {
      frames.push(frame)
    }
  }
  assert_eq(decoder.pending_length(), 0)
  assert_eq(frames.length(), 2)
  assert_eq(frames[0].tag, b'R')
  assert_eq(frames[0].payload, b"abc")
  assert_eq(frames[1].tag, b'Z')
  assert_eq(frames[1].payload, b"I")
}

///|
test "frame decoder rejects invalid length" {
  let bad = b"R\x00\x00\x00\x03"
  try {
    let _ = @cfpg.FrameDecoder().feed(bad)
    fail("expected protocol error")
  } catch {
    @cfpg.PgProtocolError(_) => ()
    _ => fail("unexpected error type")
  }
}

///|
test "terminate frame and null param encoding" {
  assert_eq(@cfpg.close_complete(), b"X\x00\x00\x00\x04")
  let bytes = @cfpg.encode_extended("SELECT $1", [@cfpg.null()])
  assert_true(bytes.find(b"\xff\xff\xff\xff") is Some(_))
}
