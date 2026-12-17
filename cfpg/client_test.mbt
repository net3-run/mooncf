///|
test "affected rows command tags" {
  assert_eq(@cfpg.affected_rows_from_tag("INSERT 0 3"), 3L)
  assert_eq(@cfpg.affected_rows_from_tag("UPDATE 7"), 7L)
  assert_eq(@cfpg.affected_rows_from_tag("DELETE 2"), 2L)
  assert_eq(@cfpg.affected_rows_from_tag("SELECT 5"), 5L)
  assert_eq(@cfpg.affected_rows_from_tag("CREATE TABLE"), 0L)
}

///|
test "result set column helpers" {
  let result = @cfpg.ResultSet::empty(command_tag="SELECT 0")
  assert_eq(result.column_names().length(), 0)
  assert_eq(result.row_count(), 0)
  assert_eq(result.column_index("x"), None)
  assert_true(result.get(0, "x") is None)
}

///|
priv struct MockPgTransport {
  reads : @deque.Deque[Bytes]
  writes : Array[Bytes]
  mut closed : Bool
}

///|
impl @socket.Transport for MockPgTransport with fn write(self, data) {
  self.writes.push(data.to_owned())
  data.length()
}

///|
impl @socket.Transport for MockPgTransport with fn read(self) {
  self.reads.pop_front()
}

///|
impl @socket.Transport for MockPgTransport with fn start_tls(_self) {
  ()
}

///|
impl @socket.Transport for MockPgTransport with fn close(self) {
  self.closed = true
}

///|
impl @socket.Transport for MockPgTransport with fn is_closed(self) {
  self.closed
}

///|
impl @socket.Transport for MockPgTransport with fn set_timeout(_self, _ms) {
  ()
}

///|
fn pg_be_u16(n : Int32) -> Bytes {
  let b = @buffer.Buffer(capacity=2)
  b.write_uint16_be(n.to_uint16())
  b.to_bytes()
}

///|
fn pg_be_i32(n : Int32) -> Bytes {
  let b = @buffer.Buffer(capacity=4)
  b.write_int_be(n)
  b.to_bytes()
}

///|
fn pg_join(parts : Array[Bytes]) -> Bytes {
  let b = @buffer.Buffer()
  for p in parts {
    b.write_bytesview(p)
  }
  b.to_bytes()
}

///|
test "mock pg transport query error and terminate close" {
  let row_desc = pg_join([
    pg_be_u16(1),
    b"v\x00",
    pg_be_i32(0),
    pg_be_u16(0),
    pg_be_i32(23),
    pg_be_u16(4),
    pg_be_i32(-1),
    pg_be_u16(0),
  ])
  let data_row = pg_join([pg_be_u16(1), pg_be_i32(2), b"42"])
  let query_reply = pg_join([
    @cfpg.encode_frame(b'T', row_desc),
    @cfpg.encode_frame(b'D', data_row),
    @cfpg.encode_frame(b'C', b"SELECT 1\x00"),
    @cfpg.encode_frame(b'Z', b"I"),
  ])
  let err_reply = pg_join([
    @cfpg.encode_frame(b'E', b"SERROR\x00C42P01\x00Mmissing table\x00\x00"),
    @cfpg.encode_frame(b'Z', b"I"),
  ])
  let transport : MockPgTransport = {
    reads: @deque.Deque([query_reply, err_reply]),
    writes: [],
    closed: false,
  }
  let client = @cfpg.PgClient::from_transport(transport)
  let result = client.query("SELECT 42 AS v")
  assert_eq(result.row_count(), 1)
  assert_eq(result.get(0, "v").bind(v => v.as_int()), Some(42L))
  let got_err = try {
    let _ = client.query("SELECT * FROM missing")
    ""
  } catch {
    @cfpg.PgServerError(err) => err.code
    _ => ""
  }
  assert_eq(got_err, "42P01")
  client.close()
  assert_true(transport.closed)
  assert_eq(
    transport.writes[transport.writes.length() - 1],
    b"X\x00\x00\x00\x04",
  )
}
