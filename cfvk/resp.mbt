///|
/// RESP3 value model. Bulk payloads stay as bytes for binary safety.
pub enum Resp {
  Simple(String)
  Bulk(Bytes)
  Int(Int64)
  Double(Double)
  Bool(Bool)
  Null
  Array(Array[Resp])
  Map(Array[(Resp, Resp)])
  Set(Array[Resp])
  Error(String)
  BlobError(Bytes)
  Verbatim(String, Bytes)
  Push(Array[Resp])
  Big(String)
}

///|
/// Command argument. Text is encoded as UTF-8; Bin is sent as-is.
pub enum Arg {
  Text(String)
  Bin(Bytes)
  Int(Int64)
  Bool(Bool)
  Float(Double)
}

///|
pub fn text(value : String) -> Arg {
  Text(value)
}

///|
pub fn bin(value : Bytes) -> Arg {
  Bin(value)
}

///|
pub fn int(value : Int64) -> Arg {
  Int(value)
}

///|
pub fn boolean(value : Bool) -> Arg {
  Bool(value)
}

///|
pub fn float(value : Double) -> Arg {
  Float(value)
}

///|
pub fn Resp::as_text(self : Resp) -> String? {
  match self {
    Simple(s) | Error(s) | Big(s) => Some(s)
    Bulk(b) | BlobError(b) => Some(@utf8.decode_lossy(b))
    _ => None
  }
}

///|
pub fn Resp::as_bytes(self : Resp) -> Bytes? {
  match self {
    Bulk(b) | BlobError(b) => Some(b)
    Simple(s) | Error(s) | Big(s) => Some(@utf8.encode(s))
    Verbatim(_, b) => Some(b)
    _ => None
  }
}

///|
pub fn Resp::as_int(self : Resp) -> Int64? {
  match self {
    Int(i) => Some(i)
    Bulk(b) | BlobError(b) => {
      let s = @utf8.decode_lossy(b)
      try {
        Some(@string.parse_int64(s))
      } catch {
        _ => None
      }
    }
    Simple(s) => {
      try {
        Some(@string.parse_int64(s))
      } catch {
        _ => None
      }
    }
    _ => None
  }
}

///|
pub fn Resp::is_null(self : Resp) -> Bool {
  match self {
    Null => true
    _ => false
  }
}

///|
pub fn Resp::is_error(self : Resp) -> Bool {
  match self {
    Error(_) | BlobError(_) => true
    _ => false
  }
}

///|
pub fn Resp::error_message(self : Resp) -> String? {
  match self {
    Error(s) => Some(s)
    BlobError(b) => Some(@utf8.decode_lossy(b))
    _ => None
  }
}

///|
pub suberror RespError {
  RespError(String)
}

///|
pub fn RespError::message(self : RespError) -> String {
  match self {
    RespError(msg) => msg
  }
}
