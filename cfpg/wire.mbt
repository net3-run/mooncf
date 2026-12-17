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
  priv mut pending : @buffer.Buffer
}

///|
pub fn FrameDecoder::FrameDecoder() -> FrameDecoder {
  { pending: @buffer.Buffer() }
}

///|
pub fn FrameDecoder::pending_length(self : FrameDecoder) -> Int32 {
  self.pending.length()
}

///|
fn u32_be(view : ArrayView[Byte], offset : Int32) -> Int32 {
  let b0 = view[offset].to_int()
  let b1 = view[offset + 1].to_int()
  let b2 = view[offset + 2].to_int()
  let b3 = view[offset + 3].to_int()
  (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
}

///|
pub fn FrameDecoder::feed(self : FrameDecoder, chunk : BytesView) -> Array[Frame] raise PgProtocolError {
  self.pending.write_bytesview(chunk)
  let view = self.pending.view()
  let mut pos = 0
  let out : Array[Frame] = []
  while view.length() - pos >= HEADER_LEN {
    let tag = view[pos]
    let len = u32_be(view, pos + 1)
    if len < 4 || len > MAX_FRAME_LEN {
      raise PgProtocolError("invalid PostgreSQL frame length: " + len.to_string())
    }
    let total = 1 + len
    if view.length() - pos < total {
      break
    }
    let payload = Bytes::from_array(view[pos + HEADER_LEN:pos + total])
    out.push({ tag, payload, })
    pos += total
  }
  if pos > 0 {
    if pos >= view.length() {
      self.pending.reset()
    } else {
      self.pending = @buffer.from_array(view[pos:])
    }
  }
  out
}
