///|
pub fn base64_encode(data : BytesView) -> String {
  @base64.encode(data)
}

///|
pub fn base64_decode(text : String) -> Bytes raise CodecError {
  if text.length() % 4 != 0 {
    raise CodecError("invalid base64 length")
  }
  @base64.decode(text) catch {
    _ => raise CodecError("invalid base64")
  }
}
