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
  match resp {
    Int(value) => value
    _ =>
      match resp.as_int() {
        Some(value) => value
        None => raise ValkeyError("expected integer reply from Valkey")
      }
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
fn push_set_options(
  args : Array[Arg],
  ex~ : Int64? = None,
  px~ : Int64? = None,
  nx~ : Bool = false,
  xx~ : Bool = false,
  keep_ttl~ : Bool = false,
  get~ : Bool = false,
) -> Unit {
  if nx {
    args.push(text("NX"))
  }
  if xx {
    args.push(text("XX"))
  }
  if get {
    args.push(text("GET"))
  }
  match ex {
    Some(seconds) => {
      args.push(text("EX"))
      args.push(int(seconds))
    }
    None => ()
  }
  match px {
    Some(ms) => {
      args.push(text("PX"))
      args.push(int(ms))
    }
    None => ()
  }
  if keep_ttl {
    args.push(text("KEEPTTL"))
  }
}

///|
pub async fn ping(conn : Client) -> String raise ValkeyError {
  let resp = conn.cmd_text(["PING"])
  reply_text(resp)
}

///|
pub async fn echo(conn : Client, message : String) -> String raise ValkeyError {
  let resp = conn.cmd([text("ECHO"), text(message)])
  reply_text(resp)
}

///|
pub async fn get(conn : Client, key : String) -> String? raise ValkeyError {
  let resp = conn.cmd([text("GET"), text(key)])
  reply_text_opt(resp)
}

///|
pub async fn get_bytes(conn : Client, key : String) -> Bytes? raise ValkeyError {
  let resp = conn.cmd([text("GET"), text(key)])
  reply_bytes_opt(resp)
}

///|
pub async fn set(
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
  let args : Array[Arg] = [text("SET"), text(key), text(value)]
  push_set_options(args, ex~, px~, nx~, xx~, keep_ttl~, get~)
  let resp = conn.cmd(args)
  reply_text_opt(resp)
}

///|
pub async fn set_bytes(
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
  let args : Array[Arg] = [text("SET"), text(key), bin(value)]
  push_set_options(args, ex~, px~, nx~, xx~, keep_ttl~, get~)
  let resp = conn.cmd(args)
  reply_text_opt(resp)
}

///|
pub async fn setnx(conn : Client, key : String, value : String) -> Bool raise ValkeyError {
  match set(conn, key, value, nx=true) {
    Some(_) => true
    None => false
  }
}

///|
pub async fn del(conn : Client, keys : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("DEL")]
  for key in keys {
    args.push(text(key))
  }
  reply_int(conn.cmd(args))
}

///|
pub async fn del_one(conn : Client, key : String) -> Bool raise ValkeyError {
  del(conn, [key]) > 0L
}

///|
pub async fn exists(conn : Client, keys : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("EXISTS")]
  for key in keys {
    args.push(text(key))
  }
  reply_int(conn.cmd(args))
}

///|
pub async fn expire(conn : Client, key : String, seconds : Int64) -> Bool raise ValkeyError {
  reply_int(conn.cmd([text("EXPIRE"), text(key), int(seconds)])) > 0L
}

///|
pub async fn pexpire(conn : Client, key : String, ms : Int64) -> Bool raise ValkeyError {
  reply_int(conn.cmd([text("PEXPIRE"), text(key), int(ms)])) > 0L
}

///|
pub async fn ttl(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("TTL"), text(key)]))
}

///|
pub async fn pttl(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("PTTL"), text(key)]))
}

///|
pub async fn incr(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("INCR"), text(key)]))
}

///|
pub async fn incr_by(conn : Client, key : String, delta : Int64) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("INCRBY"), text(key), int(delta)]))
}

///|
pub async fn decr(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("DECR"), text(key)]))
}

///|
pub async fn decr_by(conn : Client, key : String, delta : Int64) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("DECRBY"), text(key), int(delta)]))
}

///|
pub async fn mget(conn : Client, keys : Array[String]) -> Array[String?] raise ValkeyError {
  let args : Array[Arg] = [text("MGET")]
  for key in keys {
    args.push(text(key))
  }
  match conn.cmd(args) {
    Null => []
    Array(items) => {
      let out : Array[String?] = []
      for item in items {
        out.push(reply_text_opt(item))
      }
      out
    }
    _ => raise ValkeyError("expected array reply from MGET")
  }
}

///|
pub async fn mget_bytes(conn : Client, keys : Array[String]) -> Array[Bytes?] raise ValkeyError {
  let args : Array[Arg] = [text("MGET")]
  for key in keys {
    args.push(text(key))
  }
  match conn.cmd(args) {
    Null => []
    Array(items) => {
      let out : Array[Bytes?] = []
      for item in items {
        out.push(reply_bytes_opt(item))
      }
      out
    }
    _ => raise ValkeyError("expected array reply from MGET")
  }
}

///|
pub async fn mset(conn : Client, pairs : Array[(String, String)]) -> Bool raise ValkeyError {
  let args : Array[Arg] = [text("MSET")]
  for pair in pairs {
    args.push(text(pair.0))
    args.push(text(pair.1))
  }
  reply_ok(conn.cmd(args))
}

///|
pub async fn strlen(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("STRLEN"), text(key)]))
}

///|
pub async fn append(conn : Client, key : String, value : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("APPEND"), text(key), text(value)]))
}

///|
pub async fn getset(conn : Client, key : String, value : String) -> String? raise ValkeyError {
  let resp = conn.cmd([text("GETSET"), text(key), text(value)])
  reply_text_opt(resp)
}
