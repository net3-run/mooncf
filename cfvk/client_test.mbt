///|
test "hello_args without auth" {
  let out = @cfvk.encode_command(@cfvk.hello_args())
  assert_eq(out, b"*2\r\n$5\r\nHELLO\r\n$1\r\n3\r\n")
}

///|
test "hello_args with auth and client name" {
  let out = @cfvk.encode_command(
    @cfvk.hello_args(
      username=Some("u"),
      password=Some("p"),
      client_name=Some("n"),
    ),
  )
  assert_eq(
    out, b"*7\r\n$5\r\nHELLO\r\n$1\r\n3\r\n$4\r\nAUTH\r\n$1\r\nu\r\n$1\r\np\r\n$7\r\nSETNAME\r\n$1\r\nn\r\n",
  )
}

///|
test "hello_args password only uses default user" {
  let out = @cfvk.encode_command(@cfvk.hello_args(password=Some("secret")))
  assert_eq(
    out, b"*5\r\n$5\r\nHELLO\r\n$1\r\n3\r\n$4\r\nAUTH\r\n$7\r\ndefault\r\n$6\r\nsecret\r\n",
  )
}

///|
priv struct MockValkeyTransport {
  reads : @deque.Deque[Bytes]
  writes : Array[Bytes]
  mut closed : Bool
}

///|
impl @socket.Transport for MockValkeyTransport with fn write(self, data) {
  self.writes.push(data.to_owned())
  data.length()
}

///|
impl @socket.Transport for MockValkeyTransport with fn read(self) {
  self.reads.pop_front()
}

///|
impl @socket.Transport for MockValkeyTransport with fn start_tls(_self) {
  ()
}

///|
impl @socket.Transport for MockValkeyTransport with fn close(self) {
  self.closed = true
}

///|
impl @socket.Transport for MockValkeyTransport with fn is_closed(self) {
  self.closed
}

///|
impl @socket.Transport for MockValkeyTransport with fn set_timeout(_self, _ms) {
  ()
}

///|
test "mock valkey connect_with get set pipeline and close" {
  let transport : MockValkeyTransport = {
    reads: @deque.Deque([
      b"%1\r\n+server\r\n$6\r\nvalkey\r\n", b"+OK\r\n", b"$5\r\nhello\r\n", b":1\r\n$5\r\nhello\r\n",
    ]),
    writes: [],
    closed: false,
  }
  let conn = @cfvk.connect_with(transport, password=Some("secret"))
  assert_eq(@cfvk.set(conn, "k", "hello"), Some("OK"))
  assert_eq(@cfvk.get(conn, "k"), Some("hello"))
  let replies = @cfvk.pipeline(conn, [@cfvk.args_incr("n"), @cfvk.args_get("k")])
  assert_eq(replies.length(), 2)
  assert_eq(replies[0].as_int(), Some(1L))
  assert_eq(replies[1].as_text(), Some("hello"))
  conn.close()
  assert_true(transport.closed)
}

///|
test "mock valkey connect_with closes transport on invalid HELLO reply" {
  let transport : MockValkeyTransport = {
    reads: @deque.Deque([b"+OK\r\n"]),
    writes: [],
    closed: false,
  }
  let failed = try {
    let _ = @cfvk.connect_with(transport)
    false
  } catch {
    @cfvk.ValkeyError(_) => true
  }
  assert_true(failed)
  assert_true(transport.closed)
}
