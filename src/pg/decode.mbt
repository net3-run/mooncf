///|
/// PostgreSQL backend message decoding and OID value mapping.

///|
pub const OID_BOOL : Int32 = 16

///|
pub const OID_BYTEA : Int32 = 17

///|
pub const OID_INT8 : Int32 = 20

///|
pub const OID_INT2 : Int32 = 21

///|
pub const OID_INT4 : Int32 = 23

///|
pub const OID_OID : Int32 = 26

///|
pub const OID_FLOAT4 : Int32 = 700

///|
pub const OID_FLOAT8 : Int32 = 701

///|
pub const OID_TEXT : Int32 = 25

///|
pub const OID_VARCHAR : Int32 = 1043

///|
pub const OID_BPCHAR : Int32 = 1042

///|
pub const OID_JSON : Int32 = 114

///|
pub const OID_JSONB : Int32 = 3802

///|
pub const OID_NUMERIC : Int32 = 1700

///|
pub const OID_TIMESTAMP : Int32 = 1114

///|
pub const OID_TIMESTAMPTZ : Int32 = 1184

///|
pub const OID_UUID : Int32 = 2950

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
    Text(s) =>
      try {
        Some(@string.parse_int64(s))
      } catch {
        _ => None
      }
    _ => None
  }
}

///|
pub fn PgValue::is_null(self : PgValue) -> Bool {
  match self {
    Null => true
    _ => false
  }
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
pub impl Show for PgError with output(self, logger) {
  logger.write_string(self.message)
  if self.code != "" {
    logger.write_string(" (" + self.code + ")")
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
fn be_i16(data : Bytes, offset : Int32) -> Int32 {
  let hi = data[offset].to_int()
  let lo = data[offset + 1].to_int()
  if hi >= 128 {
    ((hi << 8) | lo) - 65536
  } else {
    (hi << 8) | lo
  }
}

///|
fn be_u16(data : Bytes, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
fn be_i32(data : Bytes, offset : Int32) -> Int32 {
  (data[offset].to_int() << 24) |
  (data[offset + 1].to_int() << 16) |
  (data[offset + 2].to_int() << 8) |
  data[offset + 3].to_int()
}

///|
fn cstring_end(data : Bytes, start : Int32) -> Int32 raise PgProtocolError {
  let mut pos = start
  while pos < data.length() {
    if data[pos] == b'\x00' {
      return pos
    }
    pos += 1
  }
  raise PgProtocolError("missing NUL terminator in PostgreSQL message")
}

///|
fn cstring(data : Bytes, start : Int32) -> (String, Int32) raise PgProtocolError {
  let end = cstring_end(data, start)
  (@utf8.decode_lossy(data[start:end]), end + 1)
}

///|
pub fn parse_auth(payload : Bytes) -> AuthMessage raise PgProtocolError {
  if payload.length() < 4 {
    raise PgProtocolError("short Authentication message")
  }
  let code = be_i32(payload, 0)
  match code {
    0 => AuthOk
    3 => CleartextPassword
    5 => {
      if payload.length() != 8 {
        raise PgProtocolError("invalid MD5 salt length")
      }
      Md5Password(Bytes::from_array(payload[4:8].to_array()))
    }
    10 => {
      let mechanisms : Array[String] = []
      let mut pos = 4
      while pos < payload.length() {
        if payload[pos] == b'\x00' {
          break
        }
        let (name, next) = cstring(payload, pos)
        mechanisms.push(name)
        pos = next
      }
      Sasl(mechanisms)
    }
    11 => SaslContinue(@utf8.decode_lossy(payload[4:payload.length()]))
    12 => SaslFinal(@utf8.decode_lossy(payload[4:payload.length()]))
    other => OtherAuth(other)
  }
}

///|
pub fn parse_row_description(payload : Bytes) -> Array[Column] raise PgProtocolError {
  if payload.length() < 2 {
    raise PgProtocolError("short RowDescription")
  }
  let count = be_u16(payload, 0)
  let columns : Array[Column] = []
  let mut pos = 2
  for i = 0; i < count; i = i + 1 {
    let (name, next) = cstring(payload, pos)
    pos = next
    if pos + 18 > payload.length() {
      raise PgProtocolError("truncated RowDescription column")
    }
    columns.push({
      name,
      table_oid: be_i32(payload, pos),
      column_id: be_i16(payload, pos + 4),
      type_oid: be_i32(payload, pos + 6),
      type_size: be_i16(payload, pos + 10),
      type_modifier: be_i32(payload, pos + 12),
      format: be_i16(payload, pos + 16),
    })
    pos += 18
  }
  columns
}

///|
fn read_binary_int(payload : Bytes, len : Int32) -> Int64 {
  if len == 2 {
    be_i16(payload, 0).to_int64()
  } else if len == 4 {
    be_i32(payload, 0).to_int64()
  } else if len == 8 {
    let hi = be_i32(payload, 0).to_int64()
    let lo = be_i32(payload, 4).to_uint().to_int64()
    (hi << 32) | lo
  } else {
    0L
  }
}

///|
fn decode_column_value(column : Column, raw : Bytes) -> PgValue {
  if column.type_oid == OID_BOOL {
    if column.format == 1 {
      if raw.length() == 1 {
        return Bool(raw[0].to_int() != 0)
      }
    } else {
      if raw.length() == 1 && raw[0] == b't' {
        return Bool(true)
      }
      if raw.length() == 1 && raw[0] == b'f' {
        return Bool(false)
      }
    }
  }
  if column.type_oid == OID_BYTEA {
    if column.format == 1 {
      return Bytes(raw)
    }
    // text format is hex with "\x" prefix
    if raw.length() >= 2 && raw[0] == b'\\' && raw[1] == b'x' {
      let hex_text = @utf8.decode_lossy(raw[2:raw.length()])
      let decoded = try {
        Some(hex_decode(hex_text))
      } catch {
        _ => None
      }
      match decoded {
        Some(bytes) => return Bytes(bytes)
        None => return Text("@hex:" + hex_text)
      }
    }
    return Text(@utf8.decode_lossy(raw))
  }
  if column.type_oid == OID_INT8 ||
    column.type_oid == OID_INT2 ||
    column.type_oid == OID_INT4 ||
    column.type_oid == OID_OID {
    if column.format == 1 {
      return Int(read_binary_int(raw, raw.length()))
    }
    let text = @utf8.decode_lossy(raw)
    let parsed = try {
      Some(@string.parse_int64(text))
    } catch {
      _ => None
    }
    match parsed {
      Some(i) => return Int(i)
      None => return Text(text)
    }
  }
  if column.type_oid == OID_FLOAT4 || column.type_oid == OID_FLOAT8 {
    if column.format == 0 {
      let text = @utf8.decode_lossy(raw)
      let parsed = try {
        Some(@string.parse_double(text))
      } catch {
        _ => None
      }
      match parsed {
        Some(f) => return Float(f)
        None => return Text(text)
      }
    }
    if column.type_oid == OID_FLOAT8 && raw.length() == 8 {
      let bits = (be_i32(raw, 0).to_uint64() << 32) | be_i32(raw, 4).to_uint().to_uint64()
      return Float(bits.reinterpret_as_double())
    }
    return Bytes(raw)
  }
  Text(@utf8.decode_lossy(raw))
}

///|
pub fn parse_data_row(
  payload : Bytes,
  columns : Array[Column],
  type_map~ : Map[Int32, (Bytes) -> PgValue]? = None,
) -> Array[PgValue] raise PgProtocolError {
  if payload.length() < 2 {
    raise PgProtocolError("short DataRow")
  }
  let count = be_u16(payload, 0)
  if count != columns.length() {
    raise PgProtocolError("DataRow column count mismatch")
  }
  let out : Array[PgValue] = []
  let mut pos = 2
  for i = 0; i < count; i = i + 1 {
    if pos + 4 > payload.length() {
      raise PgProtocolError("truncated DataRow length")
    }
    let len = be_i32(payload, pos)
    pos += 4
    if len == -1 {
      out.push(Null)
      continue
    }
    if len < 0 || pos + len > payload.length() {
      raise PgProtocolError("invalid DataRow field length")
    }
    let raw = Bytes::from_array(payload[pos:pos + len].to_array())
    pos += len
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
  let mut pos = 0
  while pos < payload.length() && payload[pos] != b'\x00' {
    let tag = payload[pos]
    let (value, next) = cstring(payload, pos + 1)
    match tag {
      b'S' => severity = value
      b'V' => if severity == "" { severity = value }
      b'C' => code = value
      b'M' => message = value
      b'D' => detail = Some(value)
      b'H' => hint = Some(value)
      b'n' => constraint = Some(value)
      b't' => table = Some(value)
      b'c' => column = Some(value)
      _ => ()
    }
    pos = next
  }
  { severity, code, message, detail, hint, constraint, table, column }
}

///|
pub fn parse_notice(payload : Bytes) -> PgError raise PgProtocolError {
  parse_error(payload)
}

///|
pub fn parse_parameter_status(payload : Bytes) -> (String, String) raise PgProtocolError {
  let (name, pos) = cstring(payload, 0)
  let (value, _) = cstring(payload, pos)
  (name, value)
}

///|
pub fn parse_ready_for_query(payload : Bytes) -> Byte raise PgProtocolError {
  if payload.length() != 1 {
    raise PgProtocolError("invalid ReadyForQuery")
  }
  payload[0]
}

///|
pub fn parse_command_complete(payload : Bytes) -> String {
  try {
    let (tag, _) = cstring(payload, 0)
    tag
  } catch {
    _ => ""
  }
}

///|
pub fn parse_backend_key(payload : Bytes) -> (Int32, Int32) raise PgProtocolError {
  if payload.length() != 8 {
    raise PgProtocolError("invalid BackendKeyData")
  }
  (be_i32(payload, 0), be_i32(payload, 4))
}

///|
pub fn parse_notification(payload : Bytes) -> (Int32, String, String) raise PgProtocolError {
  if payload.length() < 4 {
    raise PgProtocolError("invalid NotificationResponse")
  }
  let pid = be_i32(payload, 0)
  let (channel, pos) = cstring(payload, 4)
  let (message, _) = cstring(payload, pos)
  (pid, channel, message)
}

///|
pub fn parse_parameter_description(payload : Bytes) -> Array[Int32] raise PgProtocolError {
  if payload.length() < 2 {
    raise PgProtocolError("short ParameterDescription")
  }
  let count = be_u16(payload, 0)
  if payload.length() != 2 + count * 4 {
    raise PgProtocolError("invalid ParameterDescription length")
  }
  let out : Array[Int32] = []
  for i = 0; i < count; i = i + 1 {
    out.push(be_i32(payload, 2 + i * 4))
  }
  out
}

///|
pub fn parse_data_row_count(payload : Bytes) -> Int32 raise PgProtocolError {
  if payload.length() < 2 {
    raise PgProtocolError("short DataRow")
  }
  be_u16(payload, 0)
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
    Text(s) =>
      try {
        Some(@string.parse_double(s))
      } catch {
        _ => None
      }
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
