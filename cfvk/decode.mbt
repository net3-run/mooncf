///|
/// Incremental RESP3 decoder. Input may be split at any byte boundary and may
/// contain multiple replies in one chunk.

///|
const MAX_LINE : Int32 = 65536

///|
const MAX_BULK : Int64 = 512L * 1024L * 1024L

///|
const MAX_ELEMENTS : Int64 = 1000000L

///|
const MAX_DEPTH : Int32 = 128

///|
priv enum ParseResult {
  Parsed(Resp, Int32)
  NeedMore
}

///|
pub struct Decoder {
  priv mut pending : @buffer.Buffer
}

///|
pub fn Decoder::Decoder() -> Decoder {
  { pending: @buffer.Buffer() }
}

///|
pub fn Decoder::pending_length(self : Decoder) -> Int32 {
  self.pending.length()
}

///|
fn find_crlf(view : ArrayView[Byte], start : Int32) -> Int32? {
  let len = view.length()
  let mut i = start
  while i + 1 < len {
    if view[i] == b'\r' && view[i + 1] == b'\n' {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
fn bytes_view_slice(view : ArrayView[Byte], start : Int32, end : Int32) -> Bytes {
  Bytes::from_array(view[start:end])
}

///|
fn line_string(view : ArrayView[Byte], start : Int32, end : Int32) -> String {
  @utf8.decode_lossy(bytes_view_slice(view, start, end))
}

///|
fn parse_i64_line(view : ArrayView[Byte], start : Int32, end : Int32) -> Int64 raise RespError {
  let text = line_string(view, start, end)
  try {
    @string.parse_int64(text)
  } catch {
    _ => raise RespError("invalid RESP integer: " + text)
  }
}

///|
fn parse_double_line(view : ArrayView[Byte], start : Int32, end : Int32) -> Double raise RespError {
  let text = line_string(view, start, end)
  if text == "inf" {
    return 1.0 / 0.0
  }
  if text == "-inf" {
    return -1.0 / 0.0
  }
  if text == "nan" {
    return 0.0 / 0.0
  }
  try {
    @string.parse_double(text)
  } catch {
    _ => raise RespError("invalid RESP double: " + text)
  }
}

///|
fn parse_len(view : ArrayView[Byte], start : Int32, end : Int32, label : String) -> Int64 raise RespError {
  let value = parse_i64_line(view, start, end)
  if value < -1L {
    raise RespError("negative RESP " + label + " length: " + value.to_string())
  }
  let max = if label == "bulk" || label == "verbatim" || label == "blob error" {
    MAX_BULK
  } else {
    MAX_ELEMENTS
  }
  if value > max {
    raise RespError("RESP " + label + " length too large: " + value.to_string())
  }
  value
}

///|
fn parse_bulk_payload(
  view : ArrayView[Byte],
  crlf : Int32,
  len : Int64,
) -> (Bytes, Int32)? raise RespError {
  let start = crlf + 2
  let data_len = len.to_int()
  let next = start + data_len + 2
  if next > view.length() {
    return None
  }
  if view[next - 2] != b'\r' || view[next - 1] != b'\n' {
    raise RespError("RESP bulk payload missing CRLF")
  }
  Some((bytes_view_slice(view, start, start + data_len), next))
}

///|
fn parse_value(
  view : ArrayView[Byte],
  pos : Int32,
  depth : Int32,
) -> ParseResult raise RespError {
  if pos >= view.length() {
    return NeedMore
  }
  if depth <= 0 {
    raise RespError("RESP nesting too deep")
  }
  let kind = view[pos]
  let line_start = pos + 1
  let crlf = match find_crlf(view, line_start) {
    Some(i) => i
    None => {
      if view.length() - pos > MAX_LINE {
        raise RespError("RESP line too long")
      }
      return NeedMore
    }
  }
  if crlf - pos > MAX_LINE {
    raise RespError("RESP line too long")
  }
  let next_line = crlf + 2
  match kind {
    b'+' => Parsed(Simple(line_string(view, line_start, crlf)), next_line)
    b'-' => Parsed(Error(line_string(view, line_start, crlf)), next_line)
    b':' => Parsed(Int(parse_i64_line(view, line_start, crlf)), next_line)
    b'(' => Parsed(Big(line_string(view, line_start, crlf)), next_line)
    b',' => Parsed(Double(parse_double_line(view, line_start, crlf)), next_line)
    b'_' => {
      if crlf != line_start {
        raise RespError("invalid RESP null line")
      }
      Parsed(Null, next_line)
    }
    b'#' => {
      let text = line_string(view, line_start, crlf)
      match text {
        "t" => Parsed(Bool(true), next_line)
        "f" => Parsed(Bool(false), next_line)
        _ => raise RespError("invalid RESP bool: " + text)
      }
    }
    b'$' => {
      let len = parse_len(view, line_start, crlf, "bulk")
      if len == -1L {
        return Parsed(Null, next_line)
      }
      match parse_bulk_payload(view, crlf, len) {
        Some((data, next)) => Parsed(Bulk(data), next)
        None => NeedMore
      }
    }
    b'!' => {
      let len = parse_len(view, line_start, crlf, "blob error")
      if len == -1L {
        return Parsed(Null, next_line)
      }
      match parse_bulk_payload(view, crlf, len) {
        Some((data, next)) => Parsed(BlobError(data), next)
        None => NeedMore
      }
    }
    b'=' => {
      let len = parse_len(view, line_start, crlf, "verbatim")
      if len == -1L {
        return Parsed(Null, next_line)
      }
      match parse_bulk_payload(view, crlf, len) {
        Some((data, next)) => {
          if data.length() < 4 || data[3] != b':' {
            raise RespError("invalid RESP verbatim payload")
          }
          let encoding = @utf8.decode_lossy(data[0:3])
          let body = Bytes::from_array(data[4:].to_array())
          Parsed(Verbatim(encoding, body), next)
        }
        None => NeedMore
      }
    }
    b'*' | b'~' | b'>' => {
      let count = parse_len(view, line_start, crlf, "array")
      if count == -1L {
        return Parsed(Null, next_line)
      }
      let n = count.to_int()
      let items : Array[Resp] = []
      let mut cursor = next_line
      for i = 0; i < n; i = i + 1 {
        match parse_value(view, cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(item, next) => {
            items.push(item)
            cursor = next
          }
        }
      }
      let value = match kind {
        b'~' => Set(items)
        b'>' => Push(items)
        _ => Array(items)
      }
      Parsed(value, cursor)
    }
    b'%' => {
      let count = parse_len(view, line_start, crlf, "map")
      if count == -1L {
        return Parsed(Null, next_line)
      }
      let n = count.to_int()
      let pairs : Array[(Resp, Resp)] = []
      let mut cursor = next_line
      for i = 0; i < n; i = i + 1 {
        let key = match parse_value(view, cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(v, next) => {
            cursor = next
            v
          }
        }
        let value = match parse_value(view, cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(v, next) => {
            cursor = next
            v
          }
        }
        pairs.push((key, value))
      }
      Parsed(Map(pairs), cursor)
    }
    b'|' => {
      let count = parse_len(view, line_start, crlf, "attribute")
      if count == -1L {
        return Parsed(Null, next_line)
      }
      let n = count.to_int()
      let mut cursor = next_line
      for i = 0; i < n; i = i + 1 {
        match parse_value(view, cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(_, next) => cursor = next
        }
        match parse_value(view, cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(_, next) => cursor = next
        }
      }
      // Attributes are metadata for the following value.
      parse_value(view, cursor, depth)
    }
    _ => raise RespError("invalid RESP3 prefix byte: " + kind.to_int().to_string())
  }
}

///|
pub fn Decoder::feed(self : Decoder, chunk : BytesView) -> Array[Resp] raise RespError {
  self.pending.write_bytesview(chunk)
  let view = self.pending.view()
  let mut pos = 0
  let out : Array[Resp] = []
  while pos < view.length() {
    match parse_value(view, pos, MAX_DEPTH) {
      NeedMore => break
      Parsed(value, next) => {
        out.push(value)
        pos = next
      }
    }
  }
  if pos > 0 {
    if pos >= view.length() {
      self.pending.reset()
    } else {
      let rest = @buffer.from_array(view[pos:])
      self.pending = rest
    }
  }
  out
}

///|
pub fn decode_all(data : Bytes) -> Array[Resp] raise RespError {
  let decoder = Decoder()
  decoder.feed(data)
}
