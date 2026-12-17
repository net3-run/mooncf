///|
pub fn hex_encode(data : BytesView) -> String {
  @hex.encode(data)
}

///|
pub fn hex_decode(text : String) -> Bytes raise CodecError {
  @hex.decode(text) catch {
    _ => raise CodecError("invalid hex")
  }
}
