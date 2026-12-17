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
  Parsed(Resp, BytesView)
  NeedMore
}

///|
pub struct Decoder {
  priv mut pending : Bytes
}

///|
pub fn Decoder::Decoder() -> Decoder {
  { pending: b"", }
}

///|
pub fn Decoder::pending_length(self : Decoder) -> Int32 {
  self.pending.length()
}

///|
fn parse_i64_line(line : BytesView) -> Int64 raise RespError {
  let text = @utf8.decode_lossy(line)
  @string.parse_int64(text) catch {
    _ => raise RespError("invalid RESP integer: \{text}")
  }
}

///|
fn parse_double_line(line : BytesView) -> Double raise RespError {
  let text = @utf8.decode_lossy(line)
  match text {
    "inf" => 1.0 / 0.0
    "-inf" => -1.0 / 0.0
    "nan" => 0.0 / 0.0
    _ =>
      @string.parse_double(text) catch {
        _ => raise RespError("invalid RESP double: \{text}")
      }
  }
}

///|
fn parse_len(
  line : BytesView,
  is_bytes : Bool,
  label : String,
) -> Int64 raise RespError {
  let value = parse_i64_line(line)
  if value < -1L {
    raise RespError("negative RESP \{label} length: \{value}")
  }
  let max = if is_bytes { MAX_BULK } else { MAX_ELEMENTS }
  if value > max {
    raise RespError("RESP \{label} length too large: \{value}")
  }
  value
}

///|
fn parse_bulk_payload(
  rest : BytesView,
  len : Int64,
) -> (Bytes, BytesView)? raise RespError {
  let n = len.to_int()
  if rest.length() < n + 2 {
    return None
  }
  if rest[n] != b'\r' || rest[n + 1] != b'\n' {
    raise RespError("RESP bulk payload missing CRLF")
  }
  Some((rest[:n].to_owned(), rest[n + 2:]))
}

///|
fn parse_bulk_like(
  line : BytesView,
  rest : BytesView,
  label : String,
  wrap : (Bytes) -> Resp raise RespError,
) -> ParseResult raise RespError {
  let len = parse_len(line, true, label)
  if len == -1L {
    return Parsed(Null, rest)
  }
  match parse_bulk_payload(rest, len) {
    Some((data, next)) => Parsed(wrap(data), next)
    None => NeedMore
  }
}

///|
fn parse_value(view : BytesView, depth : Int32) -> ParseResult raise RespError {
  if view.length() == 0 {
    return NeedMore
  }
  if depth <= 0 {
    raise RespError("RESP nesting too deep")
  }
  let kind = view[0]
  let after_kind = view[1:]
  let crlf = match after_kind.find(b"\r\n") {
    Some(offset) => offset
    None => {
      if view.length() > MAX_LINE {
        raise RespError("RESP line too long")
      }
      return NeedMore
    }
  }
  if crlf + 1 > MAX_LINE {
    raise RespError("RESP line too long")
  }
  let line = after_kind[:crlf]
  let next_line = after_kind[crlf + 2:]
  match kind {
    b'+' => Parsed(Simple(@utf8.decode_lossy(line)), next_line)
    b'-' => Parsed(Error(@utf8.decode_lossy(line)), next_line)
    b':' => Parsed(Int(parse_i64_line(line)), next_line)
    b'(' => Parsed(Big(@utf8.decode_lossy(line)), next_line)
    b',' => Parsed(Double(parse_double_line(line)), next_line)
    b'_' => {
      if line.length() != 0 {
        raise RespError("invalid RESP null line")
      }
      Parsed(Null, next_line)
    }
    b'#' => {
      let text = @utf8.decode_lossy(line)
      match text {
        "t" => Parsed(Bool(true), next_line)
        "f" => Parsed(Bool(false), next_line)
        _ => raise RespError("invalid RESP bool: \{text}")
      }
    }
    b'$' => parse_bulk_like(line, next_line, "bulk", data => Bulk(data))
    b'!' =>
      parse_bulk_like(line, next_line, "blob error", data => BlobError(data))
    b'=' =>
      parse_bulk_like(line, next_line, "verbatim", data => {
        if data.length() < 4 || data[3] != b':' {
          raise RespError("invalid RESP verbatim payload")
        }
        Verbatim(@utf8.decode_lossy(data[:3]), data[4:].to_owned())
      })
    b'*' | b'~' | b'>' => {
      let count = parse_len(line, false, "array")
      if count == -1L {
        return Parsed(Null, next_line)
      }
      let items : Array[Resp] = []
      let mut cursor = next_line
      for _ in 0..<count.to_int() {
        match parse_value(cursor, depth - 1) {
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
      let count = parse_len(line, false, "map")
      if count == -1L {
        return Parsed(Null, next_line)
      }
      let pairs : Array[(Resp, Resp)] = []
      let mut cursor = next_line
      for _ in 0..<count.to_int() {
        let key = match parse_value(cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(v, next) => {
            cursor = next
            v
          }
        }
        let value = match parse_value(cursor, depth - 1) {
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
      let count = parse_len(line, false, "attribute")
      if count == -1L {
        return Parsed(Null, next_line)
      }
      let mut cursor = next_line
      for _ in 0..<count.to_int() {
        match parse_value(cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(_, next) => cursor = next
        }
        match parse_value(cursor, depth - 1) {
          NeedMore => return NeedMore
          Parsed(_, next) => cursor = next
        }
      }
      // Attributes are metadata for the following value.
      parse_value(cursor, depth)
    }
    _ => raise RespError("invalid RESP3 prefix byte: \{kind.to_int()}")
  }
}

///|
pub fn Decoder::feed(
  self : Decoder,
  chunk : BytesView,
) -> Array[Resp] raise RespError {
  let combined = if self.pending.length() == 0 {
    b""
  } else {
    let buf = @buffer.Buffer(capacity=self.pending.length() + chunk.length())
    buf.write_bytesview(self.pending)
    buf.write_bytesview(chunk)
    buf.to_bytes()
  }
  let mut view = if self.pending.length() == 0 { chunk } else { combined[:] }
  let out : Array[Resp] = []
  while view.length() > 0 {
    match parse_value(view, MAX_DEPTH) {
      NeedMore => break
      Parsed(value, next) => {
        out.push(value)
        view = next
      }
    }
  }
  self.pending = if view.length() == 0 { b"" } else { view.to_owned() }
  out
}

///|
pub fn decode_all(data : Bytes) -> Array[Resp] raise RespError {
  Decoder().feed(data)
}
