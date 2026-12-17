///|
/// PostgreSQL backend message decoding and OID value mapping.

///|
pub(all) enum PgValue {
  Null
  Bool(Bool)
  Int(Int64)
  Float(Double)
  Text(String)
  Bytes(Bytes)
}

///|
pub fn PgValue::as_text(self : PgValue) -> String? {
  match self {
    Text(s) => Some(s)
    Int(i) => Some(i.to_string())
    Float(f) => Some(f.to_string())
    Bool(b) => Some(if b { "t" } else { "f" })
    Bytes(b) => Some(@utf8.decode_lossy(b))
    Null => None
  }
}

///|
pub fn PgValue::as_int(self : PgValue) -> Int64? {
  match self {
    Int(i) => Some(i)
    Text(s) => Some(@string.parse_int64(s)) catch { _ => None }
    _ => None
  }
}

///|
pub fn PgValue::is_null(self : PgValue) -> Bool {
  self is Null
}

///|
pub struct Column {
  name : String
  table_oid : Int32
  column_id : Int32
  type_oid : Int32
  type_size : Int32
  type_modifier : Int32
  format : Int32
}

///|
pub struct ResultSet {
  columns : Array[Column]
  rows : Array[Array[PgValue]]
  command_tag : String
}

///|
pub fn ResultSet::empty(command_tag~ : String = "") -> ResultSet {
  { columns: [], rows: [], command_tag, }
}

///|
pub struct PgError {
  severity : String
  code : String
  message : String
  detail : String?
  hint : String?
  constraint : String?
  table : String?
  column : String?
}

///|
pub impl Show for PgError with fn output(self, logger) {
  logger.write_string(self.message)
  if self.code != "" {
    logger.write_string(" (\{self.code})")
  }
}

///|
pub(all) enum AuthMessage {
  AuthOk
  CleartextPassword
  Md5Password(Bytes)
  Sasl(Array[String])
  SaslContinue(String)
  SaslFinal(String)
  OtherAuth(Int32)
}

///|
pub let type_oid : Int32 = OID_TEXT

///|
fn cstring(view : BytesView) -> (String, BytesView) raise PgProtocolError {
  for i in 0..<view.length() {
    if view[i] == b'\x00' {
      return (@utf8.decode_lossy(view[:i]), view[i + 1:])
    }
  }
  raise PgProtocolError("missing NUL terminator in PostgreSQL message")
}

///|
pub fn parse_auth(payload : Bytes) -> AuthMessage raise PgProtocolError {
  guard payload[:] is [i32be(code), .. rest] else {
    raise PgProtocolError("short Authentication message")
  }
  match code {
    0 => AuthOk
    3 => CleartextPassword
    5 => {
      if rest.length() != 4 {
        raise PgProtocolError("invalid MD5 salt length")
      }
      Md5Password(rest.to_owned())
    }
    10 => {
      let mechanisms : Array[String] = []
      let mut view = rest
      while view.length() > 0 && view[0] != b'\x00' {
        let (name, next) = cstring(view)
        mechanisms.push(name)
        view = next
      }
      Sasl(mechanisms)
    }
    11 => SaslContinue(@utf8.decode_lossy(rest))
    12 => SaslFinal(@utf8.decode_lossy(rest))
    other => OtherAuth(other)
  }
}

///|
pub fn parse_row_description(
  payload : Bytes,
) -> Array[Column] raise PgProtocolError {
  guard payload[:] is [u16be(count), .. rest] else {
    raise PgProtocolError("short RowDescription")
  }
  let columns : Array[Column] = []
  let mut view = rest
  for _ in 0..<count.reinterpret_as_int() {
    let (name, after_name) = cstring(view)
    guard after_name
      is [
        i32be(table_oid),
        i16be(column_id),
        i32be(type_oid),
        i16be(type_size),
        i32be(type_modifier),
        i16be(format),
        .. next,
      ] else {
      raise PgProtocolError("truncated RowDescription column")
    }
    columns.push({
      name,
      table_oid,
      column_id,
      type_oid,
      type_size,
      type_modifier,
      format,
    })
    view = next
  }
  columns
}

///|
fn read_binary_int(payload : BytesView) -> Int64 {
  match payload {
    [i16be(v)] => v.to_int64()
    [i32be(v)] => v.to_int64()
    [i64be(v)] => v
    _ => 0L
  }
}

///|
fn decode_column_value(column : Column, raw : Bytes) -> PgValue {
  match column.type_oid {
    OID_BOOL =>
      if column.format == 1 {
        if raw.length() == 1 {
          return Bool(raw[0] != b'\x00')
        }
      } else if raw.length() == 1 {
        if raw[0] == b't' {
          return Bool(true)
        }
        if raw[0] == b'f' {
          return Bool(false)
        }
      }
    OID_BYTEA => {
      if column.format == 1 {
        return Bytes(raw)
      }
      // text format is hex with "\x" prefix
      if raw is [b'\\', b'x', .. hex_bytes] {
        let hex_text = @utf8.decode_lossy(hex_bytes)
        return Bytes(@codec.hex_decode(hex_text)) catch {
          _ => Text("@hex:" + hex_text)
        }
      }
      return Text(@utf8.decode_lossy(raw))
    }
    OID_INT8 | OID_INT2 | OID_INT4 | OID_OID => {
      if column.format == 1 {
        return Int(read_binary_int(raw[:]))
      }
      let text = @utf8.decode_lossy(raw)
      return Int(@string.parse_int64(text)) catch { _ => Text(text) }
    }
    OID_FLOAT4 | OID_FLOAT8 => {
      if column.format == 0 {
        let text = @utf8.decode_lossy(raw)
        return Float(@string.parse_double(text)) catch { _ => Text(text) }
      }
      if column.type_oid == OID_FLOAT8 && raw[:] is [u64be(bits)] {
        return Float(bits.reinterpret_as_double())
      }
      return Bytes(raw)
    }
    _ => ()
  }
  Text(@utf8.decode_lossy(raw))
}

///|
pub fn parse_data_row(
  payload : Bytes,
  columns : Array[Column],
  type_map~ : Map[Int32, (Bytes) -> PgValue]? = None,
) -> Array[PgValue] raise PgProtocolError {
  guard payload[:] is [u16be(count_u), .. initial] else {
    raise PgProtocolError("short DataRow")
  }
  let count = count_u.reinterpret_as_int()
  if count != columns.length() {
    raise PgProtocolError("DataRow column count mismatch")
  }
  let out : Array[PgValue] = []
  let mut view = initial
  for i in 0..<count {
    guard view is [i32be(len), .. rest] else {
      raise PgProtocolError("truncated DataRow length")
    }
    if len == -1 {
      out.push(Null)
      view = rest
      continue
    }
    if len < 0 || rest.length() < len {
      raise PgProtocolError("invalid DataRow field length")
    }
    let raw = rest[:len].to_owned()
    view = rest[len:]
    let column = columns[i]
    let value = match type_map {
      Some(map) =>
        match map.get(column.type_oid) {
          Some(decode) => decode(raw)
          None => decode_column_value(column, raw)
        }
      None => decode_column_value(column, raw)
    }
    out.push(value)
  }
  out
}

///|
pub fn parse_error(payload : Bytes) -> PgError raise PgProtocolError {
  let mut severity = ""
  let mut code = ""
  let mut message = ""
  let mut detail : String? = None
  let mut hint : String? = None
  let mut constraint : String? = None
  let mut table : String? = None
  let mut column : String? = None
  let mut view = payload[:]
  while view is [tag, .. rest] && tag != b'\x00' {
    let (value, next) = cstring(rest)
    match tag {
      ERR_FIELD_SEVERITY => severity = value
      ERR_FIELD_SEVERITY_NONLOCALIZED => if severity == "" { severity = value }
      ERR_FIELD_CODE => code = value
      ERR_FIELD_MESSAGE => message = value
      ERR_FIELD_DETAIL => detail = Some(value)
      ERR_FIELD_HINT => hint = Some(value)
      ERR_FIELD_CONSTRAINT => constraint = Some(value)
      ERR_FIELD_TABLE => table = Some(value)
      ERR_FIELD_COLUMN => column = Some(value)
      _ => ()
    }
    view = next
  }
  { severity, code, message, detail, hint, constraint, table, column, }
}

///|
pub fn parse_notice(payload : Bytes) -> PgError raise PgProtocolError {
  parse_error(payload)
}

///|
pub fn parse_parameter_status(
  payload : Bytes,
) -> (String, String) raise PgProtocolError {
  let (name, rest) = cstring(payload[:])
  let (value, _) = cstring(rest)
  (name, value)
}

///|
pub fn parse_ready_for_query(payload : Bytes) -> Byte raise PgProtocolError {
  guard payload[:] is [status] else {
    raise PgProtocolError("invalid ReadyForQuery")
  }
  status
}

///|
pub fn parse_command_complete(payload : Bytes) -> String {
  cstring(payload[:]).0 catch {
    _ => ""
  }
}

///|
pub fn parse_backend_key(
  payload : Bytes,
) -> (Int32, Int32) raise PgProtocolError {
  guard payload[:] is [i32be(pid), i32be(key)] else {
    raise PgProtocolError("invalid BackendKeyData")
  }
  (pid, key)
}

///|
pub fn parse_notification(
  payload : Bytes,
) -> (Int32, String, String) raise PgProtocolError {
  guard payload[:] is [i32be(pid), .. rest] else {
    raise PgProtocolError("invalid NotificationResponse")
  }
  let (channel, next) = cstring(rest)
  let (message, _) = cstring(next)
  (pid, channel, message)
}

///|
pub fn parse_parameter_description(
  payload : Bytes,
) -> Array[Int32] raise PgProtocolError {
  guard payload[:] is [u16be(count_u), .. initial] else {
    raise PgProtocolError("short ParameterDescription")
  }
  let count = count_u.reinterpret_as_int()
  if initial.length() != count * 4 {
    raise PgProtocolError("invalid ParameterDescription length")
  }
  let out : Array[Int32] = []
  let mut rest = initial
  for _ in 0..<count {
    guard rest is [i32be(oid), .. next] else {
      raise PgProtocolError("truncated ParameterDescription")
    }
    out.push(oid)
    rest = next
  }
  out
}

///|
pub fn parse_data_row_count(payload : Bytes) -> Int32 raise PgProtocolError {
  guard payload[:] is [u16be(count), ..] else {
    raise PgProtocolError("short DataRow")
  }
  count.reinterpret_as_int()
}

///|
pub fn PgValue::as_bytes(self : PgValue) -> Bytes? {
  match self {
    Bytes(b) => Some(b)
    Text(s) => Some(@utf8.encode(s))
    _ => None
  }
}

///|
pub fn PgValue::as_float(self : PgValue) -> Double? {
  match self {
    Float(f) => Some(f)
    Int(i) => Some(i.to_double())
    Text(s) => Some(@string.parse_double(s)) catch { _ => None }
    _ => None
  }
}

///|
pub fn PgValue::as_bool(self : PgValue) -> Bool? {
  match self {
    Bool(b) => Some(b)
    _ => None
  }
}
