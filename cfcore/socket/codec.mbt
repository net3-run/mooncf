///|
/// Convert raw bytes to a JS string with one byte per UTF-16 code unit.
/// This is the zero-UTF-8-decode binary bridge used by wasm-gc host imports.
pub fn bytes_to_latin1(bytes : BytesView) -> String {
  let sb = StringBuilder(capacity=bytes.length())
  for b in bytes {
    sb.write_char(b.to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Convert a host binary string (one byte per code unit) back to Bytes.
pub fn latin1_to_bytes(str : StringView) -> Bytes {
  let len = str.length()
  Bytes::makei(len, i => {
    let code = str[i].to_int()
    if code > 0xff {
      abort("binary string contains non-byte code unit")
    }
    code.to_byte()
  })
}

///|
pub fn latin1_to_bytes_view(str : StringView) -> Bytes {
  latin1_to_bytes(str)
}
