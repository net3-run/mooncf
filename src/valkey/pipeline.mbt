///|
/// Pipeline and MULTI/EXEC transactions.

///|
fn collect_replies(client : Client, count : Int32, out : Array[Resp]) -> Unit raise ValkeyError {
  while out.length() < count {
    if !client.queue.is_empty() {
      out.push(client.queue.remove(0))
      continue
    }
    let chunk = try {
      client.transport.read()
    } catch {
      @socket.SocketError(msg) => raise ValkeyError(msg)
    }
    match chunk {
      Some(data) => {
        let values = try {
          client.decoder.feed(data)
        } catch {
          RespError(msg) => raise ValkeyError("RESP3 decode error: " + msg)
        }
        for value in values {
          match value {
            Push(_) => client.pushes.push(value)
            _ => client.queue.push(value)
          }
        }
      }
      None => raise ValkeyError("Valkey connection closed by peer")
    }
  }
}

///|
/// Send already-encoded pipeline bytes and collect exactly `count` replies.
/// Server error replies stay in the returned array instead of raising.
pub fn Client::send_pipeline_raw(
  self : Client,
  bytes : Bytes,
  count : Int32,
) -> Array[Resp] raise ValkeyError {
  if self.closed || self.transport.is_closed() {
    raise ValkeyError("Valkey connection closed")
  }
  let written = try {
    self.transport.write(bytes)
  } catch {
    @socket.SocketError(msg) => raise ValkeyError(msg)
  }
  if written != bytes.length() {
    raise ValkeyError("Valkey short write")
  }
  let out : Array[Resp] = []
  collect_replies(self, count, out)
  out
}

///|
pub async fn pipeline(
  conn : Client,
  commands : Array[Array[Arg]],
) -> Array[Resp] raise ValkeyError {
  let count = commands.length()
  let bytes = encode_pipeline(commands)
  conn.send_pipeline_raw(bytes, count)
}

///|
pub async fn pipeline_text(
  conn : Client,
  commands : Array[Array[String]],
) -> Array[Resp] raise ValkeyError {
  let count = commands.length()
  let buf = @buffer.Buffer()
  for command in commands {
    let encoded = encode_text_command(command)
    buf.write_bytesview(encoded)
  }
  conn.send_pipeline_raw(buf.to_bytes(), count)
}

///|
pub async fn multi(conn : Client) -> Bool raise ValkeyError {
  let resp = conn.cmd_text(["MULTI"])
  reply_ok(resp)
}

///|
pub async fn discard(conn : Client) -> Bool raise ValkeyError {
  let resp = conn.cmd_text(["DISCARD"])
  reply_ok(resp)
}

///|
pub async fn exec(conn : Client) -> Array[Resp]? raise ValkeyError {
  match conn.cmd_text(["EXEC"]) {
    Null => None
    Array(items) => Some(items)
    _ => raise ValkeyError("expected array or null reply from EXEC")
  }
}

///|
/// Run MULTI + commands + EXEC in one pipelined round trip.
pub async fn transaction(
  conn : Client,
  commands : Array[Array[Arg]],
) -> Array[Resp] raise ValkeyError {
  let all : Array[Array[Arg]] = []
  all.push([text("MULTI")])
  for command in commands {
    all.push(command)
  }
  all.push([text("EXEC")])
  let replies = pipeline(conn, all)
  if replies.length() != all.length() {
    raise ValkeyError("transaction reply count mismatch")
  }
  // First reply must be +OK for MULTI.
  match replies[0] {
    Simple(s) if s == "OK" => ()
    Error(s) => raise ValkeyError("MULTI failed: " + s)
    _ => raise ValkeyError("expected OK reply from MULTI")
  }
  let last = replies[replies.length() - 1]
  match last {
    Null => []
    Array(items) => items
    Error(s) => raise ValkeyError("EXEC failed: " + s)
    BlobError(b) => raise ValkeyError("EXEC failed: " + @utf8.decode_lossy(b))
    _ => raise ValkeyError("expected array or null reply from EXEC")
  }
}
