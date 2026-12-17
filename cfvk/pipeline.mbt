///|
/// Pipeline and MULTI/EXEC transactions.

///|
fn collect_replies(
  client : Client,
  count : Int32,
  out : Array[Resp],
) -> Unit raise ValkeyError {
  while out.length() < count {
    if client.queue.pop_front() is Some(resp) {
      out.push(resp)
      continue
    }
    let chunk = client.transport.read() catch {
      @socket.SocketError(msg) => raise ValkeyError(msg)
    }
    match chunk {
      Some(data) => {
        let values = client.decoder.feed(data) catch {
          RespError(msg) => raise ValkeyError("RESP3 decode error: \{msg}")
        }
        for value in values {
          if value is Push(_) {
            client.pushes.push(value)
          } else {
            client.queue.push_back(value)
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
  if self.is_closed() {
    raise ValkeyError("Valkey connection closed")
  }
  let written = self.transport.write(bytes) catch {
    @socket.SocketError(msg) => raise ValkeyError(msg)
  }
  if written != bytes.length() {
    raise ValkeyError("Valkey short write: \{written}/\{bytes.length()}")
  }
  let out : Array[Resp] = []
  collect_replies(self, count, out)
  out
}

///|
pub fn pipeline(
  conn : Client,
  commands : Array[Array[Arg]],
) -> Array[Resp] raise ValkeyError {
  conn.send_pipeline_raw(encode_pipeline(commands), commands.length())
}

///|
pub fn pipeline_text(
  conn : Client,
  commands : Array[Array[String]],
) -> Array[Resp] raise ValkeyError {
  let buf = @buffer.Buffer(capacity=commands.length() * 32)
  for command in commands {
    encode_text_args_to(buf, command)
  }
  conn.send_pipeline_raw(buf.to_bytes(), commands.length())
}

///|
pub fn multi(conn : Client) -> Bool raise ValkeyError {
  reply_ok(conn.cmd(args_multi()))
}

///|
pub fn discard(conn : Client) -> Bool raise ValkeyError {
  reply_ok(conn.cmd(args_discard()))
}

///|
pub fn exec(conn : Client) -> Array[Resp]? raise ValkeyError {
  match conn.cmd(args_exec()) {
    Null => None
    Array(items) => Some(items)
    _ => raise ValkeyError("expected array or null reply from EXEC")
  }
}

///|
/// Run MULTI + commands + EXEC in one pipelined round trip.
pub fn transaction(
  conn : Client,
  commands : Array[Array[Arg]],
) -> Array[Resp] raise ValkeyError {
  let all : Array[Array[Arg]] = [args_multi()]
  for command in commands {
    all.push(command)
  }
  all.push(args_exec())
  let replies = pipeline(conn, all)
  if replies.length() != all.length() {
    raise ValkeyError("transaction reply count mismatch")
  }
  // First reply must be +OK for MULTI.
  match replies[0] {
    Simple(s) if s == "OK" => ()
    Error(s) => raise ValkeyError("MULTI failed: \{s}")
    _ => raise ValkeyError("expected OK reply from MULTI")
  }
  let last = replies[replies.length() - 1]
  match last {
    Null => []
    Array(items) => items
    Error(s) => raise ValkeyError("EXEC failed: \{s}")
    BlobError(b) => raise ValkeyError("EXEC failed: \{@utf8.decode_lossy(b)}")
    _ => raise ValkeyError("expected array or null reply from EXEC")
  }
}
