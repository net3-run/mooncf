///|
const B64_ALPHABET : Bytes = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

///|
pub fn base64_encode(data : BytesView) -> String {
  let out = @buffer.Buffer()
  let len = data.length()
  let mut i = 0
  while i + 3 <= len {
    let n = (data[i].to_int() << 16) | (data[i + 1].to_int() << 8) | data[i + 2].to_int()
    out.write_byte(B64_ALPHABET[(n >> 18) & 63])
    out.write_byte(B64_ALPHABET[(n >> 12) & 63])
    out.write_byte(B64_ALPHABET[(n >> 6) & 63])
    out.write_byte(B64_ALPHABET[n & 63])
    i += 3
  }
  let rem = len - i
  if rem == 1 {
    let n = data[i].to_int() << 16
    out.write_byte(B64_ALPHABET[(n >> 18) & 63])
    out.write_byte(B64_ALPHABET[(n >> 12) & 63])
    out.write_byte(b'=')
    out.write_byte(b'=')
  } else if rem == 2 {
    let n = (data[i].to_int() << 16) | (data[i + 1].to_int() << 8)
    out.write_byte(B64_ALPHABET[(n >> 18) & 63])
    out.write_byte(B64_ALPHABET[(n >> 12) & 63])
    out.write_byte(B64_ALPHABET[(n >> 6) & 63])
    out.write_byte(b'=')
  }
  @utf8.decode_lossy(out.to_bytes())
}

///|
fn b64_value(ch : Byte) -> Int raise PgProtocolError {
  let c = ch.to_int()
  if c >= 65 && c <= 90 {
    c - 65
  } else if c >= 97 && c <= 122 {
    c - 97 + 26
  } else if c >= 48 && c <= 57 {
    c - 48 + 52
  } else if c == 43 {
    62
  } else if c == 47 {
    63
  } else {
    raise PgProtocolError("invalid base64 character")
  }
}

///|
pub fn base64_decode(text : String) -> Bytes raise PgProtocolError {
  let bytes = @utf8.encode(text)
  let len = bytes.length()
  if len % 4 != 0 {
    raise PgProtocolError("invalid base64 length")
  }
  let out = @buffer.Buffer()
  let mut i = 0
  while i < len {
    let c0 = bytes[i]
    let c1 = bytes[i + 1]
    let c2 = bytes[i + 2]
    let c3 = bytes[i + 3]
    let v0 = b64_value(c0)
    let v1 = b64_value(c1)
    out.write_byte(((v0 << 2) | (v1 >> 4)).to_byte())
    if c2 != b'=' {
      let v2 = b64_value(c2)
      out.write_byte((((v1 & 15) << 4) | (v2 >> 2)).to_byte())
      if c3 != b'=' {
        let v3 = b64_value(c3)
        out.write_byte((((v2 & 3) << 6) | v3).to_byte())
      }
    } else if c3 != b'=' {
      raise PgProtocolError("invalid base64 padding")
    }
    i += 4
  }
  out.to_bytes()
}
