///|
/// Parameter values for PostgreSQL extended query protocol.

///|
pub enum PgParam {
  Null
  Text(String)
  Int(Int64)
  Float(Double)
  Bool(Bool)
  Bytes(Bytes)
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
pub fn encode_frame(tag : Byte, payload : BytesView) -> Bytes {
  let buf = @buffer.Buffer()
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
  let db_bytes = @utf8.encode(database)
  let user_bytes = @utf8.encode(user)
  let fields : Array[Bytes] = [
    @utf8.encode("user"), user_bytes,
    @utf8.encode("database"), db_bytes,
    @utf8.encode("client_encoding"), @utf8.encode("UTF8"),
    @utf8.encode("bytea_output"), @utf8.encode("hex"),
  ]
  for pair in extra {
    fields.push(@utf8.encode(pair.0))
    fields.push(@utf8.encode(pair.1))
  }
  let mut size = 4 + 4
  for field in fields {
    size += field.length() + 1
  }
  size += 1
  let buf = @buffer.Buffer()
  buf.write_int_be(size)
  buf.write_int_be(PROTOCOL_VERSION_3)
  for field in fields {
    buf.write_bytesview(field)
    buf.write_byte(b'\x00')
  }
  buf.write_byte(b'\x00')
  buf.to_bytes()
}

///|
pub fn simple_query(sql : String) -> Bytes {
  let sql_bytes = @utf8.encode(sql)
  let buf = @buffer.Buffer()
  buf.write_bytesview(sql_bytes)
  buf.write_byte(b'\x00')
  encode_frame(b'Q', buf.to_bytes())
}

///|
pub fn close_complete() -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_byte(b'X')
  buf.write_byte(b'\x00')
  buf.to_bytes()
}

///|
fn param_is_binary(param : PgParam) -> Bool {
  match param {
    Bytes(_) => true
    _ => false
  }
}

///|
fn param_data(param : PgParam) -> Bytes {
  match param {
    Null => b""
    Text(s) => @utf8.encode(s)
    Int(i) => @utf8.encode(i.to_string())
    Float(f) => @utf8.encode(f.to_string())
    Bool(b) => @utf8.encode(if b { "t" } else { "f" })
    Bytes(b) => b
  }
}

///|
fn encode_parse(sql : String, params : Array[PgParam], has_binary : Bool) -> Bytes {
  let sql_bytes = @utf8.encode(sql)
  let buf = @buffer.Buffer()
  buf.write_byte(b'\x00') // unnamed statement
  buf.write_bytesview(sql_bytes)
  buf.write_byte(b'\x00')
  let format_count = if has_binary { params.length() } else { 0 }
  buf.write_uint16_be(format_count.to_uint16())
  if has_binary {
    for param in params {
      match param {
        Bytes(_) => buf.write_int_be(17) // BYTEA
        _ => buf.write_int_be(0)
      }
    }
  }
  encode_frame(b'P', buf.to_bytes())
}

///|
fn encode_bind(params : Array[PgParam], has_binary : Bool) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_byte(b'\x00') // unnamed portal
  buf.write_byte(b'\x00') // unnamed statement
  let format_count = if has_binary { params.length() } else { 0 }
  buf.write_uint16_be(format_count.to_uint16())
  if has_binary {
    for param in params {
      buf.write_uint16_be(if param_is_binary(param) { 1 } else { 0 })
    }
  }
  buf.write_uint16_be(params.length().to_uint16())
  for param in params {
    match param {
      Null => buf.write_int_be(-1)
      _ => {
        let data = param_data(param)
        buf.write_int_be(data.length())
        buf.write_bytesview(data)
      }
    }
  }
  buf.write_uint16_be(0) // result formats: all text
  encode_frame(b'B', buf.to_bytes())
}

///|
pub fn describe_portal(name~ : String = "") -> Bytes {
  let name_bytes = @utf8.encode(name)
  let buf = @buffer.Buffer()
  buf.write_byte(b'P')
  buf.write_bytesview(name_bytes)
  buf.write_byte(b'\x00')
  encode_frame(b'D', buf.to_bytes())
}

///|
pub fn execute(portal~ : String = "", max_rows~ : Int32 = 0) -> Bytes {
  let name_bytes = @utf8.encode(portal)
  let buf = @buffer.Buffer()
  buf.write_bytesview(name_bytes)
  buf.write_byte(b'\x00')
  buf.write_int_be(max_rows)
  encode_frame(b'E', buf.to_bytes())
}

///|
pub fn sync() -> Bytes {
  encode_frame(b'S', b"")
}

///|
/// Escape a plain string parameter for SQL substitution is avoided by design:
/// extended query protocol is always used for parameterized SQL.

///|
/// Parse + Bind + Describe portal + Execute + Sync in one buffer.
pub fn encode_extended(sql : String, params : Array[PgParam]) -> Bytes {
  if params.length() > 65535 {
    abort("too many PostgreSQL parameters")
  }
  let mut has_binary = false
  for param in params {
    if param_is_binary(param) {
      has_binary = true
    }
  }
  let buf = @buffer.Buffer()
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
