///|
pub suberror ValkeyError {
  ValkeyError(String)
}

///|
pub fn ValkeyError::message(self : ValkeyError) -> String {
  match self {
    ValkeyError(msg) => msg
  }
}

///|
pub struct Client {
  priv transport : &@socket.Transport
  priv decoder : Decoder
  priv queue : @deque.Deque[Resp]
  priv pushes : Array[Resp]
  priv mut closed : Bool
}

///|
pub fn Client::is_closed(self : Client) -> Bool {
  self.closed || self.transport.is_closed()
}

///|
pub fn Client::close(self : Client) -> Unit {
  if !self.closed {
    self.transport.close()
    self.closed = true
  }
}

///|
pub fn Client::send_encoded(
  self : Client,
  bytes : Bytes,
) -> Resp raise ValkeyError {
  let replies = self.send_pipeline_raw(bytes, 1)
  guard replies is [resp] else {
    raise ValkeyError("unexpected reply count from Valkey")
  }
  match resp.error_message() {
    Some(msg) => raise ValkeyError(msg)
    None => resp
  }
}

///|
pub fn Client::cmd(self : Client, args : Array[Arg]) -> Resp raise ValkeyError {
  self.send_encoded(encode_command(args))
}

///|
pub fn Client::cmd_text(
  self : Client,
  args : Array[String],
) -> Resp raise ValkeyError {
  self.send_encoded(encode_text_command(args))
}

///|
pub fn Client::take_pushes(self : Client) -> Array[Resp] {
  let out = self.pushes.copy()
  self.pushes.clear()
  out
}

///|
pub fn hello_args(
  username~ : String? = None,
  password~ : String? = None,
  client_name~ : String? = None,
) -> Array[Arg] {
  let args : Array[Arg] = [text("HELLO"), text("3")]
  match (username, password) {
    (Some(user), Some(pass)) => {
      args.push(text("AUTH"))
      args.push(text(user))
      args.push(text(pass))
    }
    (None, Some(pass)) => {
      args.push(text("AUTH"))
      args.push(text("default"))
      args.push(text(pass))
    }
    (Some(_), None) | (None, None) => ()
  }
  if client_name is Some(name) {
    args.push(text("SETNAME"))
    args.push(text(name))
  }
  args
}

///|
pub fn connect_with(
  transport : &@socket.Transport,
  username~ : String? = None,
  password~ : String? = None,
  database~ : Int32? = None,
  timeout_ms~ : Int32 = 0,
  client_name~ : String? = None,
) -> Client raise ValkeyError {
  let client : Client = {
    transport,
    decoder: Decoder(),
    queue: @deque.Deque([]),
    pushes: [],
    closed: false,
  }
  errdefer client.close()
  let info = client.cmd(hello_args(username~, password~, client_name~))
  guard info is Map(_) else {
    raise ValkeyError("expected RESP3 HELLO map reply")
  }
  if database is Some(db) {
    let _ = client.cmd(args_select(db.to_int64()))
  }
  transport.set_timeout(if timeout_ms > 0 { timeout_ms } else { 0 })
  client
}

///|
pub fn connect(
  host : String,
  port~ : Int32 = 6379,
  username~ : String? = None,
  password~ : String? = None,
  database~ : Int32? = None,
  tls~ : @socket.TlsMode = @socket.TlsMode::Off,
  connect_timeout_ms~ : Int32 = 5000,
  timeout_ms~ : Int32 = 0,
  client_name~ : String? = None,
) -> Client raise ValkeyError {
  let transport = @socket.connect(
    host,
    port,
    mode=tls,
    timeout_ms=connect_timeout_ms,
  ) catch {
    @socket.SocketError(msg) => raise ValkeyError(msg)
  }
  connect_with(
    transport,
    username~,
    password~,
    database~,
    timeout_ms~,
    client_name~,
  )
}
