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
  priv transport : @socket.CfTransport
  priv decoder : Decoder
  priv queue : Array[Resp]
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
fn error_message(resp : Resp) -> String? {
  resp.error_message()
}

///|
pub fn Client::send_encoded(self : Client, bytes : Bytes) -> Resp raise ValkeyError {
  if self.closed || self.transport.is_closed() {
    raise ValkeyError("Valkey connection closed")
  }
  let written = try {
    self.transport.write(bytes)
  } catch {
    @socket.SocketError(msg) => raise ValkeyError(msg)
  }
  if written != bytes.length() {
    raise ValkeyError("Valkey short write: " + written.to_string() + "/" + bytes.length().to_string())
  }
  while self.queue.is_empty() {
    let chunk = try {
      self.transport.read()
    } catch {
      @socket.SocketError(msg) => raise ValkeyError(msg)
    }
    match chunk {
      Some(data) => {
        let values = try {
          self.decoder.feed(data)
        } catch {
          RespError(msg) => raise ValkeyError("RESP3 decode error: " + msg)
        }
        for value in values {
          match value {
            Push(_) => self.pushes.push(value)
            _ => self.queue.push(value)
          }
        }
      }
      None => raise ValkeyError("Valkey connection closed by peer")
    }
  }
  let resp = self.queue.remove(0)
  match error_message(resp) {
    Some(msg) => raise ValkeyError(msg)
    None => resp
  }
}

///|
pub async fn Client::cmd(self : Client, args : Array[Arg]) -> Resp raise ValkeyError {
  self.send_encoded(encode_command(args))
}

///|
pub async fn Client::cmd_text(self : Client, args : Array[String]) -> Resp raise ValkeyError {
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
    (Some(user), None) => {
      // Username without password is not a valid AUTH form; keep HELLO clean.
      let _ = user
    }
    (None, None) => ()
  }
  match client_name {
    Some(name) => {
      args.push(text("SETNAME"))
      args.push(text(name))
    }
    None => ()
  }
  args
}

///|
pub async fn connect(
  host : String,
  port~ : Int32 = 6379,
  username~ : String? = None,
  password~ : String? = None,
  database~ : Int? = None,
  tls~ : @socket.TlsMode = @socket.TlsMode::Off,
  connect_timeout_ms~ : Int32 = 5000,
  timeout_ms~ : Int32 = 0,
  client_name~ : String? = None,
) -> Client raise ValkeyError {
  let transport = try {
    @socket.connect(host, port, mode=tls, timeout_ms=connect_timeout_ms)
  } catch {
    @socket.SocketError(msg) => raise ValkeyError(msg)
  }
  let client : Client = {
    transport,
    decoder: Decoder(),
    queue: [],
    pushes: [],
    closed: false,
  }
  let hello = hello_args(username~, password~, client_name~)
  let info = try {
    client.cmd(hello)
  } catch {
    err => {
      client.close()
      raise err
    }
  }
  match info {
    Map(_) => ()
    _ => {
      client.close()
      raise ValkeyError("expected RESP3 HELLO map reply")
    }
  }
  match database {
    Some(db) => {
      let _ = try {
        client.cmd([text("SELECT"), text(db.to_string())])
      } catch {
        err => {
          client.close()
          raise err
        }
      }
      ()
    }
    None => ()
  }
  if timeout_ms > 0 {
    transport.set_timeout(timeout_ms)
  } else {
    transport.set_timeout(0)
  }
  client
}
