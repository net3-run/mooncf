///|
/// Hash, List, Set, ZSet and SCAN helpers built on the RESP3 client.

///|
fn reply_array_items(resp : Resp) -> Array[Resp] raise ValkeyError {
  match resp {
    Array(items) | Set(items) => items
    Null => []
    _ => raise ValkeyError("expected array/set reply from Valkey")
  }
}

///|
fn reply_text_array(resp : Resp) -> Array[String] raise ValkeyError {
  let items = reply_array_items(resp)
  let out : Array[String] = []
  for item in items {
    if !(item is Null) {
      out.push(reply_text(item))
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
          @string.parse_double(text) catch {
            _ => raise ValkeyError("expected double reply from Valkey")
          }
        None => raise ValkeyError("expected double reply from Valkey")
      }
  }
}

///|
fn push_scan_options(
  args : Array[Arg],
  pattern~ : String? = None,
  count~ : Int64? = None,
  type_~ : String? = None,
) -> Unit {
  if pattern is Some(p) {
    args.push(text("MATCH"))
    args.push(text(p))
  }
  if count is Some(n) {
    args.push(text("COUNT"))
    args.push(int(n))
  }
  if type_ is Some(kind) {
    args.push(text("TYPE"))
    args.push(text(kind))
  }
}

// ---------------------------------------------------------------------------
// Hash

///|
pub fn hget(
  conn : Client,
  key : String,
  field : String,
) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd(args_hget(key, field)))
}

///|
pub fn hget_bytes(
  conn : Client,
  key : String,
  field : String,
) -> Bytes? raise ValkeyError {
  reply_bytes_opt(conn.cmd(args_hget(key, field)))
}

///|
pub fn hset(
  conn : Client,
  key : String,
  pairs : Array[(String, String)],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_hset(key, pairs)))
}

///|
pub fn hset_one(
  conn : Client,
  key : String,
  field : String,
  value : String,
) -> Bool raise ValkeyError {
  hset(conn, key, [(field, value)]) > 0L
}

///|
pub fn hgetall(
  conn : Client,
  key : String,
) -> Map[String, String] raise ValkeyError {
  match conn.cmd(args_hgetall(key)) {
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
pub fn hdel(
  conn : Client,
  key : String,
  fields : Array[String],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_hdel(key, fields)))
}

///|
pub fn hexists(
  conn : Client,
  key : String,
  field : String,
) -> Bool raise ValkeyError {
  reply_int(conn.cmd(args_hexists(key, field))) > 0L
}

///|
pub fn hincrby(
  conn : Client,
  key : String,
  field : String,
  delta : Int64,
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_hincrby(key, field, delta)))
}

///|
pub fn hlen(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_hlen(key)))
}

///|
pub fn hkeys(conn : Client, key : String) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd([text("HKEYS"), text(key)]))
}

///|
pub fn hvals(conn : Client, key : String) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd([text("HVALS"), text(key)]))
}

// ---------------------------------------------------------------------------
// List

///|
pub fn lpush(
  conn : Client,
  key : String,
  values : Array[String],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_lpush(key, values)))
}

///|
pub fn rpush(
  conn : Client,
  key : String,
  values : Array[String],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_rpush(key, values)))
}

///|
pub fn lpop(conn : Client, key : String) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd(args_lpop(key)))
}

///|
pub fn rpop(conn : Client, key : String) -> String? raise ValkeyError {
  reply_text_opt(conn.cmd(args_rpop(key)))
}

///|
pub fn lrange(
  conn : Client,
  key : String,
  start : Int64,
  stop : Int64,
) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd(args_lrange(key, start, stop)))
}

///|
pub fn llen(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_llen(key)))
}

// ---------------------------------------------------------------------------
// Set

///|
pub fn sadd(
  conn : Client,
  key : String,
  members : Array[String],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_sadd(key, members)))
}

///|
pub fn srem(
  conn : Client,
  key : String,
  members : Array[String],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_srem(key, members)))
}

///|
pub fn smembers(conn : Client, key : String) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd(args_smembers(key)))
}

///|
pub fn sismember(
  conn : Client,
  key : String,
  member_name : String,
) -> Bool raise ValkeyError {
  reply_int(conn.cmd(args_sismember(key, member_name))) > 0L
}

///|
pub fn scard(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_scard(key)))
}

// ---------------------------------------------------------------------------
// ZSet

///|
pub fn zadd(
  conn : Client,
  key : String,
  members : Array[(Double, String)],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_zadd(key, members)))
}

///|
pub fn zrem(
  conn : Client,
  key : String,
  members : Array[String],
) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_zrem(key, members)))
}

///|
pub fn zrange(
  conn : Client,
  key : String,
  start : Int64,
  stop : Int64,
) -> Array[String] raise ValkeyError {
  reply_text_array(conn.cmd(args_zrange(key, start, stop)))
}

///|
pub fn zrange_with_scores(
  conn : Client,
  key : String,
  start : Int64,
  stop : Int64,
) -> Array[(String, Double)] raise ValkeyError {
  let args = args_zrange(key, start, stop)
  args.push(text("WITHSCORES"))
  let items = reply_array_items(conn.cmd(args))
  let out : Array[(String, Double)] = []
  // RESP3 returns nested pairs; RESP2 style flat arrays are accepted too.
  if items.length() > 0 && items[0] is Array(_) {
    for item in items {
      match item {
        Array(pair) if pair.length() == 2 =>
          out.push((reply_text(pair[0]), reply_double(pair[1])))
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
pub fn zscore(
  conn : Client,
  key : String,
  member_name : String,
) -> Double? raise ValkeyError {
  let resp = conn.cmd(args_zscore(key, member_name))
  match resp {
    Null => None
    _ => Some(reply_double(resp))
  }
}

///|
pub fn zcard(conn : Client, key : String) -> Int64 raise ValkeyError {
  reply_int(conn.cmd(args_zcard(key)))
}

///|
pub fn zincrby(
  conn : Client,
  key : String,
  delta : Double,
  member_name : String,
) -> Double raise ValkeyError {
  reply_double(
    conn.cmd([text("ZINCRBY"), text(key), float(delta), text(member_name)]),
  )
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
  let args = args_scan(cursor)
  push_scan_options(args, pattern~, count~, type_~)
  args
}

///|
fn parse_scan_reply(resp : Resp) -> (String, Array[String]) raise ValkeyError {
  match resp {
    Array(items) if items.length() == 2 =>
      (reply_text(items[0]), reply_text_array(items[1]))
    _ => raise ValkeyError("expected [cursor, keys] reply from SCAN")
  }
}

///|
pub fn scan(
  conn : Client,
  cursor : String,
  pattern~ : String? = None,
  count~ : Int64? = None,
  type_~ : String? = None,
) -> (String, Array[String]) raise ValkeyError {
  parse_scan_reply(conn.cmd(scan_args(cursor, pattern~, count~, type_~)))
}

///|
pub fn scan_all(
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
pub fn hscan(
  conn : Client,
  key : String,
  cursor : String,
  pattern~ : String? = None,
  count~ : Int64? = None,
) -> (String, Map[String, String]) raise ValkeyError {
  let args = args_hscan(key, cursor)
  push_scan_options(args, pattern~, count~)
  let (next, flat) = parse_scan_reply(conn.cmd(args))
  let out : Map[String, String] = Map([])
  let mut i = 0
  while i + 1 < flat.length() {
    out.set(flat[i], flat[i + 1])
    i += 2
  }
  (next, out)
}

///|
pub fn sscan(
  conn : Client,
  key : String,
  cursor : String,
  pattern~ : String? = None,
  count~ : Int64? = None,
) -> (String, Array[String]) raise ValkeyError {
  let args = args_sscan(key, cursor)
  push_scan_options(args, pattern~, count~)
  parse_scan_reply(conn.cmd(args))
}
