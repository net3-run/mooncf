///|
/// Hash, List, Set, ZSet and SCAN helpers built on the RESP3 client.

///|
fn reply_array_items(resp : Resp) -> Array[Resp] raise ValkeyError {
  match resp {
    Array(items) => items
    Set(items) => items
    Null => []
    _ => raise ValkeyError("expected array/set reply from Valkey")
  }
}

///|
fn reply_text_array(resp : Resp) -> Array[String] raise ValkeyError {
  let items = reply_array_items(resp)
  let out : Array[String] = []
  for item in items {
    match item {
      Null => ()
      _ => out.push(reply_text(item))
    }
  }
  out
}

///|
fn reply_double(resp : Resp) -> Double raise ValkeyError {
  match resp {
    Double(value) => value
    Int(value) => value.to_double()
    _ =>
      match resp.as_text() {
        Some(text) =>
          try {
            @string.parse_double(text)
          } catch {
            _ => raise ValkeyError("expected double reply from Valkey")
          }
        None => raise ValkeyError("expected double reply from Valkey")
      }
  }
}

///|
fn push_many(args : Array[Arg], values : Array[String]) -> Unit {
  for value in values {
    args.push(text(value))
  }
}

// ---------------------------------------------------------------------------
// Hash

///|
pub async fn hget(conn : Client, key : String, field : String) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd([text("HGET"), text(key), text(field)]))
}

///|
pub async fn hget_bytes(conn : Client, key : String, field : String) -> Bytes? raise ValkeyError {
  reply_bytes_opt(conn.cmd([text("HGET"), text(key), text(field)]))
}

///|
pub async fn hset(conn : Client, key : String, pairs : Array[(String, String)]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("HSET"), text(key)]
  for pair in pairs {
    args.push(text(pair.0))
    args.push(text(pair.1))
  }
  reply_int(conn.cmd(args))
}

///|
pub async fn hset_one(
  conn : Client,
  key : String,
  field : String,
  value : String,
) -> Bool raise ValkeyError {
  hset(conn, key, [(field, value)]) > 0L
}

///|
pub async fn hgetall(conn : Client, key : String) -> Map[String, String] raise ValkeyError {
  match conn.cmd([text("HGETALL"), text(key)]) {
    Map(pairs) => {
      let out : Map[String, String] = Map([])
      for pair in pairs {
        out.set(reply_text(pair.0), reply_text(pair.1))
      }
      out
    }
    Array(items) => {
      let out : Map[String, String] = Map([])
      let mut i = 0
      while i + 1 < items.length() {
        out.set(reply_text(items[i]), reply_text(items[i + 1]))
        i += 2
      }
      out
    }
    _ => raise ValkeyError("expected map reply from HGETALL")
  }
}

///|
pub async fn hdel(conn : Client, key : String, fields : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("HDEL"), text(key)]
  push_many(args, fields)
  reply_int(conn.cmd(args))
}

///|
pub async fn hexists(conn : Client, key : String, field : String) -> Bool raise ValkeyError {
  reply_int(conn.cmd([text("HEXISTS"), text(key), text(field)])) > 0L
}

///|
pub async fn hincrby(
  conn : Client,
  key : String,
  field : String,
  delta : Int64,
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("HINCRBY"), text(key), text(field), int(delta)]))
}

///|
pub async fn hlen(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("HLEN"), text(key)]))
}

///|
pub async fn hkeys(conn : Client, key : String) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd([text("HKEYS"), text(key)]))
}

///|
pub async fn hvals(conn : Client, key : String) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd([text("HVALS"), text(key)]))
}

// ---------------------------------------------------------------------------
// List

///|
pub async fn lpush(conn : Client, key : String, values : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("LPUSH"), text(key)]
  push_many(args, values)
  reply_int(conn.cmd(args))
}

///|
pub async fn rpush(conn : Client, key : String, values : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("RPUSH"), text(key)]
  push_many(args, values)
  reply_int(conn.cmd(args))
}

///|
pub async fn lpop(conn : Client, key : String) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd([text("LPOP"), text(key)]))
}

///|
pub async fn rpop(conn : Client, key : String) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd([text("RPOP"), text(key)]))
}

///|
pub async fn lrange(
  conn : Client,
  key : String,
  start : Int64,
  stop : Int64,
) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd([text("LRANGE"), text(key), int(start), int(stop)]))
}

///|
pub async fn llen(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("LLEN"), text(key)]))
}

// ---------------------------------------------------------------------------
// Set

///|
pub async fn sadd(conn : Client, key : String, members : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("SADD"), text(key)]
  push_many(args, members)
  reply_int(conn.cmd(args))
}

///|
pub async fn srem(conn : Client, key : String, members : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("SREM"), text(key)]
  push_many(args, members)
  reply_int(conn.cmd(args))
}

///|
pub async fn smembers(conn : Client, key : String) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd([text("SMEMBERS"), text(key)]))
}

///|
pub async fn sismember(conn : Client, key : String, member_name : String) -> Bool raise ValkeyError {
  reply_int(conn.cmd([text("SISMEMBER"), text(key), text(member_name)])) > 0L
}

///|
pub async fn scard(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("SCARD"), text(key)]))
}

// ---------------------------------------------------------------------------
// ZSet

///|
pub async fn zadd(
  conn : Client,
  key : String,
  members : Array[(Double, String)],
) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("ZADD"), text(key)]
  for pair in members {
    args.push(float(pair.0))
    args.push(text(pair.1))
  }
  reply_int(conn.cmd(args))
}

///|
pub async fn zrem(conn : Client, key : String, members : Array[String]) -> Int64 raise ValkeyError {
  let args : Array[Arg] = [text("ZREM"), text(key)]
  push_many(args, members)
  reply_int(conn.cmd(args))
}

///|
pub async fn zrange(
  conn : Client,
  key : String,
  start : Int64,
  stop : Int64,
) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd([text("ZRANGE"), text(key), int(start), int(stop)]))
}

///|
pub async fn zrange_with_scores(
  conn : Client,
  key : String,
  start : Int64,
  stop : Int64,
) -> Array[(String, Double)] raise ValkeyError {
  let resp = conn.cmd([text("ZRANGE"), text(key), int(start), int(stop), text("WITHSCORES")])
  let items = reply_array_items(resp)
  let out : Array[(String, Double)] = []
  // RESP3 returns nested pairs; RESP2 style flat arrays are accepted too.
  let nested = items.length() > 0 && items[0] is Array(_)
  if nested {
    for item in items {
      match item {
        Array(pair) if pair.length() == 2 => out.push((reply_text(pair[0]), reply_double(pair[1])))
        _ => raise ValkeyError("invalid ZRANGE WITHSCORES pair")
      }
    }
  } else {
    let mut i = 0
    while i + 1 < items.length() {
      out.push((reply_text(items[i]), reply_double(items[i + 1])))
      i += 2
    }
  }
  out
}

///|
pub async fn zscore(conn : Client, key : String, member_name : String) -> Double? raise ValkeyError {
  let resp = conn.cmd([text("ZSCORE"), text(key), text(member_name)])
  match resp {
    Null => None
    _ => Some(reply_double(resp))
  }
}

///|
pub async fn zcard(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd([text("ZCARD"), text(key)]))
}

///|
pub async fn zincrby(
  conn : Client,
  key : String,
  delta : Double,
  member_name : String,
) -> Double raise ValkeyError {
  reply_double(conn.cmd([text("ZINCRBY"), text(key), float(delta), text(member_name)]))
}

// ---------------------------------------------------------------------------
// SCAN

///|
pub fn scan_args(
  cursor : String,
  pattern~ : String? = None,
  count~ : Int64? = None,
  type_~ : String? = None,
) -> Array[Arg] {
  let args : Array[Arg] = [text("SCAN"), text(cursor)]
  match pattern {
    Some(pattern) => {
      args.push(text("MATCH"))
      args.push(text(pattern))
    }
    None => ()
  }
  match count {
    Some(n) => {
      args.push(text("COUNT"))
      args.push(int(n))
    }
    None => ()
  }
  match type_ {
    Some(kind) => {
      args.push(text("TYPE"))
      args.push(text(kind))
    }
    None => ()
  }
  args
}

///|
fn parse_scan_reply(resp : Resp) -> (String, Array[String]) raise ValkeyError {
  match resp {
    Array(items) if items.length() == 2 => {
      let cursor = reply_text(items[0])
      let keys = reply_text_array(items[1])
      (cursor, keys)
    }
    _ => raise ValkeyError("expected [cursor, keys] reply from SCAN")
  }
}

///|
pub async fn scan(
  conn : Client,
  cursor : String,
  pattern~ : String? = None,
  count~ : Int64? = None,
  type_~ : String? = None,
) -> (String, Array[String]) raise ValkeyError {
  parse_scan_reply(conn.cmd(scan_args(cursor, pattern~, count~, type_~)))
}

///|
pub async fn scan_all(
  conn : Client,
  pattern~ : String? = None,
  count~ : Int64? = None,
  type_~ : String? = None,
) -> Array[String] raise ValkeyError {
  let out : Array[String] = []
  let mut cursor = "0"
  let mut rounds = 0
  while true {
    let (next, keys) = scan(conn, cursor, pattern~, count~, type_~)
    for key in keys {
      out.push(key)
    }
    cursor = next
    rounds += 1
    if cursor == "0" || rounds >= 10000 {
      break
    }
  }
  out
}

///|
pub async fn hscan(
  conn : Client,
  key : String,
  cursor : String,
  pattern~ : String? = None,
  count~ : Int64? = None,
) -> (String, Map[String, String]) raise ValkeyError {
  let args : Array[Arg] = [text("HSCAN"), text(key), text(cursor)]
  match pattern {
    Some(pattern) => {
      args.push(text("MATCH"))
      args.push(text(pattern))
    }
    None => ()
  }
  match count {
    Some(n) => {
      args.push(text("COUNT"))
      args.push(int(n))
    }
    None => ()
  }
  match conn.cmd(args) {
    Array(items) if items.length() == 2 => {
      let next = reply_text(items[0])
      let flat = reply_text_array(items[1])
      let out : Map[String, String] = Map([])
      let mut i = 0
      while i + 1 < flat.length() {
        out.set(flat[i], flat[i + 1])
        i += 2
      }
      (next, out)
    }
    _ => raise ValkeyError("expected [cursor, fields] reply from HSCAN")
  }
}

///|
pub async fn sscan(
  conn : Client,
  key : String,
  cursor : String,
  pattern~ : String? = None,
  count~ : Int64? = None,
) -> (String, Array[String]) raise ValkeyError {
  let args : Array[Arg] = [text("SSCAN"), text(key), text(cursor)]
  match pattern {
    Some(pattern) => {
      args.push(text("MATCH"))
      args.push(text(pattern))
    }
    None => ()
  }
  match count {
    Some(n) => {
      args.push(text("COUNT"))
      args.push(int(n))
    }
    None => ()
  }
  parse_scan_reply(conn.cmd(args))
}
