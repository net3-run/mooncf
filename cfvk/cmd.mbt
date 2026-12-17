///|
/// Ergonomic wrappers for common KV / collection commands. Every helper keeps
/// command construction explicit and binary-safe while returning typed values.

///|
fn reply_text(resp : Resp) -> String raise ValkeyError {
  match resp.as_text() {
    Some(text) => text
    None => raise ValkeyError("expected text reply from Valkey")
  }
}

///|
fn reply_text_opt(resp : Resp) -> String? raise ValkeyError {
  match resp {
    Null => None
    _ =>
      match resp.as_text() {
        Some(text) => Some(text)
        None => raise ValkeyError("expected text or null reply from Valkey")
      }
  }
}

///|
fn reply_bytes_opt(resp : Resp) -> Bytes? raise ValkeyError {
  match resp {
    Null => None
    _ =>
      match resp.as_bytes() {
        Some(data) => Some(data)
        None => raise ValkeyError("expected bytes or null reply from Valkey")
      }
  }
}

///|
fn reply_int(resp : Resp) -> Int64 raise ValkeyError {
  match resp.as_int() {
    Some(value) => value
    None => raise ValkeyError("expected integer reply from Valkey")
  }
}

///|
fn reply_ok(resp : Resp) -> Bool raise ValkeyError {
  match resp {
    Simple(s) => s == "OK"
    Null => false
    _ => raise ValkeyError("expected OK reply from Valkey")
  }
}

///|
fn set_arg(
  conn : Client,
  key : String,
  value : Arg,
  ex~ : Int64? = None,
  px~ : Int64? = None,
  nx~ : Bool = false,
  xx~ : Bool = false,
  keep_ttl~ : Bool = false,
  get~ : Bool = false,
) -> String? raise ValkeyError {
  let args : Array[Arg] = [text("SET"), text(key), value]
  if nx {
    args.push(text("NX"))
  }
  if xx {
    args.push(text("XX"))
  }
  if get {
    args.push(text("GET"))
  }
  if ex is Some(seconds) {
    args.push(text("EX"))
    args.push(int(seconds))
  }
  if px is Some(ms) {
    args.push(text("PX"))
    args.push(int(ms))
  }
  if keep_ttl {
    args.push(text("KEEPTTL"))
  }
  reply_text_opt(conn.cmd(args))
}

///|
fn[T] mget_with(
  conn : Client,
  keys : Array[String],
  decode : (Resp) -> T raise ValkeyError,
) -> Array[T] raise ValkeyError {
  match conn.cmd(args_mget(keys)) {
    Null => []
    Array(items) => {
      let out : Array[T] = []
      for item in items {
        out.push(decode(item))
      }
      out
    }
    _ => raise ValkeyError("expected array reply from MGET")
  }
}

///|
pub fn ping(conn : Client) -> String raise ValkeyError {
  reply_text(conn.cmd(args_ping()))
}

///|
pub fn echo(conn : Client, message : String) -> String raise ValkeyError {
  reply_text(conn.cmd(args_echo(message)))
}

///|
pub fn get(conn : Client, key : String) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd(args_get(key)))
}

///|
pub fn get_bytes(conn : Client, key : String) -> Bytes? raise ValkeyError {
  reply_bytes_opt(conn.cmd(args_get(key)))
}

///|
pub fn set(
  conn : Client,
  key : String,
  value : String,
  ex~ : Int64? = None,
  px~ : Int64? = None,
  nx~ : Bool = false,
  xx~ : Bool = false,
  keep_ttl~ : Bool = false,
  get~ : Bool = false,
) -> String? raise ValkeyError {
  set_arg(conn, key, text(value), ex~, px~, nx~, xx~, keep_ttl~, get~)
}

///|
pub fn set_bytes(
  conn : Client,
  key : String,
  value : Bytes,
  ex~ : Int64? = None,
  px~ : Int64? = None,
  nx~ : Bool = false,
  xx~ : Bool = false,
  keep_ttl~ : Bool = false,
  get~ : Bool = false,
) -> String? raise ValkeyError {
  set_arg(conn, key, bin(value), ex~, px~, nx~, xx~, keep_ttl~, get~)
}

///|
pub fn setnx(
  conn : Client,
  key : String,
  value : String,
) -> Bool raise ValkeyError {
  set(conn, key, value, nx=true) is Some(_)
}

///|
pub fn del(conn : Client, keys : Array[String]) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_del(keys)))
}

///|
pub fn del_one(conn : Client, key : String) -> Bool raise ValkeyError {
  del(conn, [key]) > 0L
}

///|
pub fn exists(conn : Client, keys : Array[String]) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_exists(keys)))
}

///|
pub fn expire(
  conn : Client,
  key : String,
  seconds : Int64,
) -> Bool raise ValkeyError {
  reply_int(conn.cmd(args_expire(key, seconds))) > 0L
}

///|
pub fn pexpire(
  conn : Client,
  key : String,
  ms : Int64,
) -> Bool raise ValkeyError {
  reply_int(conn.cmd(args_pexpire(key, ms))) > 0L
}

///|
pub fn ttl(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_ttl(key)))
}

///|
pub fn pttl(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_pttl(key)))
}

///|
pub fn incr(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_incr(key)))
}

///|
pub fn incr_by(
  conn : Client,
  key : String,
  delta : Int64,
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_incrby(key, delta)))
}

///|
pub fn decr(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_decr(key)))
}

///|
pub fn decr_by(
  conn : Client,
  key : String,
  delta : Int64,
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_decrby(key, delta)))
}

///|
pub fn mget(
  conn : Client,
  keys : Array[String],
) -> Array[String?] raise ValkeyError {
  mget_with(conn, keys, reply_text_opt)
}

///|
pub fn mget_bytes(
  conn : Client,
  keys : Array[String],
) -> Array[Bytes?] raise ValkeyError {
  mget_with(conn, keys, reply_bytes_opt)
}

///|
pub fn mset(
  conn : Client,
  pairs : Array[(String, String)],
) -> Bool raise ValkeyError {
  reply_ok(conn.cmd(args_mset(pairs)))
}

///|
pub fn strlen(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_strlen(key)))
}

///|
pub fn append(
  conn : Client,
  key : String,
  value : String,
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_append(key, value)))
}

///|
pub fn getset(
  conn : Client,
  key : String,
  value : String,
) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd(args_getset(key, value)))
}
