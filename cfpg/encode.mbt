///|
/// Parameter values for PostgreSQL extended query protocol.

///|
pub(all) enum PgParam {
  Null
  Text(String)
  Int(Int64)
  Float(Double)
  Bool(Bool)
  Bytes(Bytes)
}

///|
pub fn null() -> PgParam {
  Null
}

///|
pub fn text(value : String) -> PgParam {
  Text(value)
}

///|
pub fn int(value : Int64) -> PgParam {
  Int(value)
}

///|
pub fn float(value : Double) -> PgParam {
  Float(value)
}

///|
pub fn boolean(value : Bool) -> PgParam {
  Bool(value)
}

///|
pub fn bytes(value : Bytes) -> PgParam {
  Bytes(value)
}

///|
fn write_cstring(buf : @buffer.Buffer, text : StringView) -> Unit {
  buf.write_string_utf8(text)
  buf.write_byte(b'\x00')
}

///|
pub fn encode_frame(tag : Byte, payload : BytesView) -> Bytes {
  let buf = @buffer.Buffer(capacity=5 + payload.length())
  buf.write_byte(tag)
  buf.write_int_be(payload.length() + 4)
  buf.write_bytesview(payload)
  buf.to_bytes()
}

///|
pub fn ssl_request() -> Bytes {
  SSL_REQUEST
}

///|
pub fn startup(
  database : String,
  user : String,
  extra~ : Array[(String, String)] = [],
) -> Bytes {
  let body = @buffer.Buffer(capacity=64 + database.length() + user.length())
  write_cstring(body, "user")
  write_cstring(body, user)
  write_cstring(body, "database")
  write_cstring(body, database)
  write_cstring(body, "client_encoding")
  write_cstring(body, "UTF8")
  write_cstring(body, "bytea_output")
  write_cstring(body, "hex")
  for pair in extra {
    write_cstring(body, pair.0)
    write_cstring(body, pair.1)
  }
  body.write_byte(b'\x00')
  let payload = body.to_bytes()
  let buf = @buffer.Buffer(capacity=8 + payload.length())
  buf.write_int_be(8 + payload.length())
  buf.write_int_be(PROTOCOL_VERSION_3)
  buf.write_bytesview(payload)
  buf.to_bytes()
}

///|
pub fn simple_query(sql : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=sql.length() + 1)
  write_cstring(buf, sql)
  encode_frame(b'Q', buf.to_bytes())
}

///|
pub fn close_complete() -> Bytes {
  encode_frame(b'X', b"")
}

///|
fn encode_parse(
  sql : String,
  params : Array[PgParam],
  has_binary : Bool,
) -> Bytes {
  let buf = @buffer.Buffer(capacity=sql.length() + 8 + params.length() * 4)
  buf.write_byte(b'\x00') // unnamed statement
  write_cstring(buf, sql)
  let format_count = if has_binary { params.length() } else { 0 }
  buf.write_uint16_be(format_count.to_uint16())
  if has_binary {
    for param in params {
      buf.write_int_be(if param is Bytes(_) { OID_BYTEA } else { 0 })
    }
  }
  encode_frame(b'P', buf.to_bytes())
}

///|
fn write_param_value(buf : @buffer.Buffer, param : PgParam) -> Unit {
  match param {
    Null => buf.write_int_be(-1)
    Bool(b) => {
      buf.write_int_be(1)
      buf.write_byte(if b { b't' } else { b'f' })
    }
    Bytes(data) => {
      buf.write_int_be(data.length())
      buf.write_bytesview(data)
    }
    Text(s) => {
      let data = @utf8.encode(s)
      buf.write_int_be(data.length())
      buf.write_bytesview(data)
    }
    Int(i) => {
      let s = i.to_string()
      buf.write_int_be(s.length())
      buf.write_string_utf8(s)
    }
    Float(f) => {
      let s = f.to_string()
      buf.write_int_be(s.length())
      buf.write_string_utf8(s)
    }
  }
}

///|
fn encode_bind(params : Array[PgParam], has_binary : Bool) -> Bytes {
  let buf = @buffer.Buffer(capacity=16 + params.length() * 8)
  buf.write_byte(b'\x00') // unnamed portal
  buf.write_byte(b'\x00') // unnamed statement
  let format_count = if has_binary { params.length() } else { 0 }
  buf.write_uint16_be(format_count.to_uint16())
  if has_binary {
    for param in params {
      buf.write_uint16_be(if param is Bytes(_) { 1 } else { 0 })
    }
  }
  buf.write_uint16_be(params.length().to_uint16())
  for param in params {
    write_param_value(buf, param)
  }
  buf.write_uint16_be(0) // result formats: all text
  encode_frame(b'B', buf.to_bytes())
}

///|
pub fn describe_portal(name~ : String = "") -> Bytes {
  let buf = @buffer.Buffer(capacity=name.length() + 2)
  buf.write_byte(b'P')
  write_cstring(buf, name)
  encode_frame(b'D', buf.to_bytes())
}

///|
pub fn execute(portal~ : String = "", max_rows~ : Int32 = 0) -> Bytes {
  let buf = @buffer.Buffer(capacity=portal.length() + 5)
  write_cstring(buf, portal)
  buf.write_int_be(max_rows)
  encode_frame(b'E', buf.to_bytes())
}

///|
pub fn sync() -> Bytes {
  encode_frame(b'S', b"")
}

///|
/// Parse + Bind + Describe portal + Execute + Sync in one buffer.
pub fn encode_extended(sql : String, params : Array[PgParam]) -> Bytes {
  if params.length() > 65535 {
    abort("too many PostgreSQL parameters")
  }
  let mut has_binary = false
  for param in params {
    if param is Bytes(_) {
      has_binary = true
      break
    }
  }
  let buf = @buffer.Buffer(capacity=sql.length() + 64 + params.length() * 12)
  buf.write_bytesview(encode_parse(sql, params, has_binary))
  buf.write_bytesview(encode_bind(params, has_binary))
  buf.write_bytesview(describe_portal())
  buf.write_bytesview(execute())
  buf.write_bytesview(sync())
  buf.to_bytes()
}

///|
/// Parse + Bind + Describe + Execute + Sync for a simple query without args.
pub fn encode_extended_simple(sql : String) -> Bytes {
  encode_extended(sql, [])
}
