///|
const HEX_DIGITS : Bytes = b"0123456789abcdef"

///|
pub fn hex_encode(data : BytesView) -> String {
  let out = @buffer.Buffer()
  for i = 0; i < data.length(); i = i + 1 {
    let b = data[i].to_int()
    out.write_byte(HEX_DIGITS[(b >> 4) & 15])
    out.write_byte(HEX_DIGITS[b & 15])
  }
  @utf8.decode_lossy(out.to_bytes())
}

///|
fn hex_value(ch : Byte) -> Int raise PgProtocolError {
  let c = ch.to_int()
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 97 && c <= 102 {
    c - 97 + 10
  } else if c >= 65 && c <= 70 {
    c - 65 + 10
  } else {
    raise PgProtocolError("invalid hex digit")
  }
}

///|
pub fn hex_decode(text : String) -> Bytes raise PgProtocolError {
  let bytes = @utf8.encode(text)
  if bytes.length() % 2 != 0 {
    raise PgProtocolError("invalid hex length")
  }
  Bytes::makei(bytes.length() / 2, i => {
    let hi = hex_value(bytes[i * 2]) catch { _ => 0 }
    let lo = hex_value(bytes[i * 2 + 1]) catch { _ => 0 }
    ((hi << 4) | lo).to_byte()
  })
}
