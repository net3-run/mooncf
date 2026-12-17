///|
/// PostgreSQL Wire Protocol v3 constants and incremental frame decoder.

///|
pub suberror PgProtocolError {
  PgProtocolError(String)
}

///|
pub fn PgProtocolError::message(self : PgProtocolError) -> String {
  match self {
    PgProtocolError(msg) => msg
  }
}

///|
pub const SSL_REQUEST : Bytes = b"\x00\x00\x00\x08\x04\xd2\x16\x2f"

///|
pub const PROTOCOL_VERSION_3 : Int32 = 196608

///|
pub const HEADER_LEN : Int32 = 5

///|
pub const MAX_FRAME_LEN : Int32 = 0x3fffffff

///|
pub struct Frame {
  tag : Byte
  payload : Bytes
}

///|
pub struct FrameDecoder {
  priv mut pending : Bytes
}

///|
pub fn FrameDecoder::FrameDecoder() -> FrameDecoder {
  { pending: b"", }
}

///|
pub fn FrameDecoder::pending_length(self : FrameDecoder) -> Int32 {
  self.pending.length()
}

///|
pub fn FrameDecoder::feed(
  self : FrameDecoder,
  chunk : BytesView,
) -> Array[Frame] raise PgProtocolError {
  let combined = if self.pending.length() == 0 {
    b""
  } else {
    let buf = @buffer.Buffer(capacity=self.pending.length() + chunk.length())
    buf.write_bytesview(self.pending)
    buf.write_bytesview(chunk)
    buf.to_bytes()
  }
  let mut view = if self.pending.length() == 0 { chunk } else { combined[:] }
  let out : Array[Frame] = []
  while view is [tag, i32be(len), .. rest] {
    if len < 4 || len > MAX_FRAME_LEN {
      raise PgProtocolError("invalid PostgreSQL frame length: \{len}")
    }
    let payload_len = len - 4
    if rest.length() < payload_len {
      break
    }
    out.push({ tag, payload: rest[:payload_len].to_owned(), })
    view = rest[payload_len:]
  }
  self.pending = if view.length() == 0 { b"" } else { view.to_owned() }
  out
}
