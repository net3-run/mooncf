///|
fn be16_bytes(n : Int32) -> Bytes {
  let b = @buffer.Buffer()
  b.write_uint16_be(n.to_uint16())
  b.to_bytes()
}

///|
fn be32_bytes(n : Int32) -> Bytes {
  let b = @buffer.Buffer()
  b.write_int_be(n)
  b.to_bytes()
}

///|
fn concat(parts : Array[Bytes]) -> Bytes {
  let b = @buffer.Buffer()
  for part in parts {
    b.write_bytesview(part)
  }
  b.to_bytes()
}

///|
test "parse auth messages" {
  assert_true(@cfpg.parse_auth(be32_bytes(0)) is @cfpg.AuthOk)
  assert_true(@cfpg.parse_auth(be32_bytes(3)) is @cfpg.CleartextPassword)
  match @cfpg.parse_auth(concat([be32_bytes(5), b"\x01\x02\x03\x04"])) {
    @cfpg.Md5Password(salt) => assert_eq(salt, b"\x01\x02\x03\x04")
    _ => fail("expected md5")
  }
  match @cfpg.parse_auth(concat([be32_bytes(10), b"SCRAM-SHA-256\x00\x00"])) {
    @cfpg.Sasl(mechs) => {
      assert_eq(mechs.length(), 1)
      assert_eq(mechs[0], "SCRAM-SHA-256")
    }
    _ => fail("expected sasl")
  }
  match @cfpg.parse_auth(concat([be32_bytes(11), b"r=abc,s=x,i=4096"])) {
    @cfpg.SaslContinue(text) => assert_eq(text, "r=abc,s=x,i=4096")
    _ => fail("expected sasl continue")
  }
  match @cfpg.parse_auth(be32_bytes(12)) {
    @cfpg.SaslFinal(text) => assert_eq(text, "")
    _ => fail("expected sasl final")
  }
}

///|
test "parse row description and data row" {
  let desc = concat([
    be16_bytes(2),
    b"id\x00",
    be32_bytes(0),
    be16_bytes(0),
    be32_bytes(23),
    be16_bytes(4),
    be32_bytes(-1),
    be16_bytes(0),
    b"name\x00",
    be32_bytes(0),
    be16_bytes(0),
    be32_bytes(25),
    be16_bytes(-1),
    be32_bytes(-1),
    be16_bytes(0),
  ])
  let columns = @cfpg.parse_row_description(desc)
  assert_eq(columns.length(), 2)
  assert_eq(columns[0].name, "id")
  assert_eq(columns[0].type_oid, 23)
  assert_eq(columns[1].name, "name")
  assert_eq(columns[1].type_oid, 25)

  let row = concat([be16_bytes(2), be32_bytes(3), b"123", be32_bytes(-1)])
  let values = @cfpg.parse_data_row(row, columns)
  assert_eq(values.length(), 2)
  match values[0] {
    @cfpg.Int(v) => assert_eq(v, 123L)
    _ => fail("expected int")
  }
  match values[1] {
    @cfpg.Null => ()
    _ => fail("expected null")
  }
}

///|
test "parse bytea hex and bool values" {
  let desc = concat([
    be16_bytes(2),
    b"b\x00",
    be32_bytes(0),
    be16_bytes(0),
    be32_bytes(17),
    be16_bytes(-1),
    be32_bytes(-1),
    be16_bytes(0),
    b"flag\x00",
    be32_bytes(0),
    be16_bytes(0),
    be32_bytes(16),
    be16_bytes(1),
    be32_bytes(-1),
    be16_bytes(0),
  ])
  let columns = @cfpg.parse_row_description(desc)
  let row = concat([
    be16_bytes(2),
    be32_bytes(6),
    b"\\x6162",
    be32_bytes(1),
    b"t",
  ])
  let values = @cfpg.parse_data_row(row, columns)
  match values[0] {
    @cfpg.Bytes(data) => assert_eq(data, b"ab")
    _ => fail("expected bytes")
  }
  match values[1] {
    @cfpg.Bool(v) => assert_true(v)
    _ => fail("expected bool")
  }
}

///|
test "parse error response" {
  let payload = concat([
    b"SERROR\x00", b"C23505\x00", b"Mduplicate key\x00", b"Ddetail text\x00", b"Hhint text\x00",
  ])
  let err = @cfpg.parse_error(payload)
  assert_eq(err.severity, "ERROR")
  assert_eq(err.code, "23505")
  assert_eq(err.message, "duplicate key")
  assert_eq(err.detail, Some("detail text"))
  assert_eq(err.hint, Some("hint text"))
}

///|
test "parse parameter status backend key notification" {
  let (name, value) = @cfpg.parse_parameter_status(
    b"server_version\x0016.0\x00",
  )
  assert_eq(name, "server_version")
  assert_eq(value, "16.0")
  let (pid, key) = @cfpg.parse_backend_key(
    concat([be32_bytes(7), be32_bytes(9)]),
  )
  assert_eq(pid, 7)
  assert_eq(key, 9)
  let (npid, channel, message) = @cfpg.parse_notification(
    concat([be32_bytes(5), b"chan\x00msg\x00"]),
  )
  assert_eq(npid, 5)
  assert_eq(channel, "chan")
  assert_eq(message, "msg")
}

///|
test "parse binary int8 and float8 values" {
  let desc = concat([
    be16_bytes(2),
    b"n\x00",
    be32_bytes(0),
    be16_bytes(0),
    be32_bytes(20),
    be16_bytes(8),
    be32_bytes(-1),
    be16_bytes(1),
    b"f\x00",
    be32_bytes(0),
    be16_bytes(0),
    be32_bytes(701),
    be16_bytes(8),
    be32_bytes(-1),
    be16_bytes(1),
  ])
  let columns = @cfpg.parse_row_description(desc)
  let int_buf = @buffer.Buffer(capacity=8)
  int_buf.write_int64_be(-42L)
  let float_buf = @buffer.Buffer(capacity=8)
  float_buf.write_uint64_be((3.5 : Double).reinterpret_as_uint64())
  let row = concat([
    be16_bytes(2),
    be32_bytes(8),
    int_buf.to_bytes(),
    be32_bytes(8),
    float_buf.to_bytes(),
  ])
  let values = @cfpg.parse_data_row(row, columns)
  assert_eq(values[0].as_int(), Some(-42L))
  assert_eq(values[1].as_float(), Some(3.5))
}
