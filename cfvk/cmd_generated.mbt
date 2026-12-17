// GEN BY tool/gen_valkey.mjs , DON'T EDIT
// source: tool/valkey_commands.json

///|
/// Generated Valkey command name tokens.
pub let command_names : Array[(String, String)] = [
  ("CMD_APPEND", "APPEND"),
  ("CMD_DECR", "DECR"),
  ("CMD_DECRBY", "DECRBY"),
  ("CMD_DEL", "DEL"),
  ("CMD_DISCARD", "DISCARD"),
  ("CMD_ECHO", "ECHO"),
  ("CMD_EXEC", "EXEC"),
  ("CMD_EXISTS", "EXISTS"),
  ("CMD_EXPIRE", "EXPIRE"),
  ("CMD_GET", "GET"),
  ("CMD_GETSET", "GETSET"),
  ("CMD_HDEL", "HDEL"),
  ("CMD_HELLO", "HELLO"),
  ("CMD_HEXISTS", "HEXISTS"),
  ("CMD_HGET", "HGET"),
  ("CMD_HGETALL", "HGETALL"),
  ("CMD_HINCRBY", "HINCRBY"),
  ("CMD_HLEN", "HLEN"),
  ("CMD_HSCAN", "HSCAN"),
  ("CMD_HSET", "HSET"),
  ("CMD_INCR", "INCR"),
  ("CMD_INCRBY", "INCRBY"),
  ("CMD_LLEN", "LLEN"),
  ("CMD_LPOP", "LPOP"),
  ("CMD_LPUSH", "LPUSH"),
  ("CMD_LRANGE", "LRANGE"),
  ("CMD_MGET", "MGET"),
  ("CMD_MSET", "MSET"),
  ("CMD_MULTI", "MULTI"),
  ("CMD_PEXPIRE", "PEXPIRE"),
  ("CMD_PING", "PING"),
  ("CMD_PTTL", "PTTL"),
  ("CMD_RPOP", "RPOP"),
  ("CMD_RPUSH", "RPUSH"),
  ("CMD_SADD", "SADD"),
  ("CMD_SCAN", "SCAN"),
  ("CMD_SCARD", "SCARD"),
  ("CMD_SELECT", "SELECT"),
  ("CMD_SET", "SET"),
  ("CMD_SETNX", "SETNX"),
  ("CMD_SISMEMBER", "SISMEMBER"),
  ("CMD_SMEMBERS", "SMEMBERS"),
  ("CMD_SREM", "SREM"),
  ("CMD_SSCAN", "SSCAN"),
  ("CMD_STRLEN", "STRLEN"),
  ("CMD_TTL", "TTL"),
  ("CMD_ZADD", "ZADD"),
  ("CMD_ZCARD", "ZCARD"),
  ("CMD_ZRANGE", "ZRANGE"),
  ("CMD_ZREM", "ZREM"),
  ("CMD_ZSCORE", "ZSCORE"),
]

///|
pub fn args_append(key : String, value : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("APPEND"))
  args.push(text(key))
  args.push(text(value))
  args
}

///|
pub const CMD_APPEND : String = "APPEND"

///|
pub fn args_decr(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("DECR"))
  args.push(text(key))
  args
}

///|
pub const CMD_DECR : String = "DECR"

///|
pub fn args_decrby(key : String, delta : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("DECRBY"))
  args.push(text(key))
  args.push(int(delta))
  args
}

///|
pub const CMD_DECRBY : String = "DECRBY"

///|
pub fn args_del(keys : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("DEL"))
  for item in keys {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_DEL : String = "DEL"

///|
pub fn args_discard() -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("DISCARD"))
  args
}

///|
pub const CMD_DISCARD : String = "DISCARD"

///|
pub fn args_echo(message : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("ECHO"))
  args.push(text(message))
  args
}

///|
pub const CMD_ECHO : String = "ECHO"

///|
pub fn args_exec() -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("EXEC"))
  args
}

///|
pub const CMD_EXEC : String = "EXEC"

///|
pub fn args_exists(keys : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("EXISTS"))
  for item in keys {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_EXISTS : String = "EXISTS"

///|
pub fn args_expire(key : String, seconds : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("EXPIRE"))
  args.push(text(key))
  args.push(int(seconds))
  args
}

///|
pub const CMD_EXPIRE : String = "EXPIRE"

///|
pub fn args_get(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("GET"))
  args.push(text(key))
  args
}

///|
pub const CMD_GET : String = "GET"

///|
pub fn args_getset(key : String, value : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("GETSET"))
  args.push(text(key))
  args.push(text(value))
  args
}

///|
pub const CMD_GETSET : String = "GETSET"

///|
pub fn args_hdel(key : String, fields : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HDEL"))
  args.push(text(key))
  for item in fields {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_HDEL : String = "HDEL"

///|
pub fn args_hello() -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HELLO"))
  args.push(text("3"))
  args
}

///|
pub const CMD_HELLO : String = "HELLO"

///|
pub fn args_hexists(key : String, field : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HEXISTS"))
  args.push(text(key))
  args.push(text(field))
  args
}

///|
pub const CMD_HEXISTS : String = "HEXISTS"

///|
pub fn args_hget(key : String, field : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HGET"))
  args.push(text(key))
  args.push(text(field))
  args
}

///|
pub const CMD_HGET : String = "HGET"

///|
pub fn args_hgetall(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HGETALL"))
  args.push(text(key))
  args
}

///|
pub const CMD_HGETALL : String = "HGETALL"

///|
pub fn args_hincrby(key : String, field : String, delta : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HINCRBY"))
  args.push(text(key))
  args.push(text(field))
  args.push(int(delta))
  args
}

///|
pub const CMD_HINCRBY : String = "HINCRBY"

///|
pub fn args_hlen(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HLEN"))
  args.push(text(key))
  args
}

///|
pub const CMD_HLEN : String = "HLEN"

///|
pub fn args_hscan(key : String, cursor : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HSCAN"))
  args.push(text(key))
  args.push(text(cursor))
  args
}

///|
pub const CMD_HSCAN : String = "HSCAN"

///|
pub fn args_hset(key : String, pairs : Array[(String, String)]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("HSET"))
  args.push(text(key))
  for pair in pairs {
    args.push(text(pair.0))
    args.push(text(pair.1))
  }
  args
}

///|
pub const CMD_HSET : String = "HSET"

///|
pub fn args_incr(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("INCR"))
  args.push(text(key))
  args
}

///|
pub const CMD_INCR : String = "INCR"

///|
pub fn args_incrby(key : String, delta : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("INCRBY"))
  args.push(text(key))
  args.push(int(delta))
  args
}

///|
pub const CMD_INCRBY : String = "INCRBY"

///|
pub fn args_llen(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("LLEN"))
  args.push(text(key))
  args
}

///|
pub const CMD_LLEN : String = "LLEN"

///|
pub fn args_lpop(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("LPOP"))
  args.push(text(key))
  args
}

///|
pub const CMD_LPOP : String = "LPOP"

///|
pub fn args_lpush(key : String, values : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("LPUSH"))
  args.push(text(key))
  for item in values {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_LPUSH : String = "LPUSH"

///|
pub fn args_lrange(key : String, start : Int64, stop : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("LRANGE"))
  args.push(text(key))
  args.push(int(start))
  args.push(int(stop))
  args
}

///|
pub const CMD_LRANGE : String = "LRANGE"

///|
pub fn args_mget(keys : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("MGET"))
  for item in keys {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_MGET : String = "MGET"

///|
pub fn args_mset(pairs : Array[(String, String)]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("MSET"))
  for pair in pairs {
    args.push(text(pair.0))
    args.push(text(pair.1))
  }
  args
}

///|
pub const CMD_MSET : String = "MSET"

///|
pub fn args_multi() -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("MULTI"))
  args
}

///|
pub const CMD_MULTI : String = "MULTI"

///|
pub fn args_pexpire(key : String, ms : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("PEXPIRE"))
  args.push(text(key))
  args.push(int(ms))
  args
}

///|
pub const CMD_PEXPIRE : String = "PEXPIRE"

///|
pub fn args_ping() -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("PING"))
  args
}

///|
pub const CMD_PING : String = "PING"

///|
pub fn args_pttl(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("PTTL"))
  args.push(text(key))
  args
}

///|
pub const CMD_PTTL : String = "PTTL"

///|
pub fn args_rpop(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("RPOP"))
  args.push(text(key))
  args
}

///|
pub const CMD_RPOP : String = "RPOP"

///|
pub fn args_rpush(key : String, values : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("RPUSH"))
  args.push(text(key))
  for item in values {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_RPUSH : String = "RPUSH"

///|
pub fn args_sadd(key : String, members : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SADD"))
  args.push(text(key))
  for item in members {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_SADD : String = "SADD"

///|
pub fn args_scan(cursor : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SCAN"))
  args.push(text(cursor))
  args
}

///|
pub const CMD_SCAN : String = "SCAN"

///|
pub fn args_scard(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SCARD"))
  args.push(text(key))
  args
}

///|
pub const CMD_SCARD : String = "SCARD"

///|
pub fn args_select(db : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SELECT"))
  args.push(int(db))
  args
}

///|
pub const CMD_SELECT : String = "SELECT"

///|
pub fn args_set(key : String, value : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SET"))
  args.push(text(key))
  args.push(text(value))
  args
}

///|
pub const CMD_SET : String = "SET"

///|
pub fn args_setnx(key : String, value : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SETNX"))
  args.push(text(key))
  args.push(text(value))
  args
}

///|
pub const CMD_SETNX : String = "SETNX"

///|
pub fn args_sismember(key : String, member_name : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SISMEMBER"))
  args.push(text(key))
  args.push(text(member_name))
  args
}

///|
pub const CMD_SISMEMBER : String = "SISMEMBER"

///|
pub fn args_smembers(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SMEMBERS"))
  args.push(text(key))
  args
}

///|
pub const CMD_SMEMBERS : String = "SMEMBERS"

///|
pub fn args_srem(key : String, members : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SREM"))
  args.push(text(key))
  for item in members {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_SREM : String = "SREM"

///|
pub fn args_sscan(key : String, cursor : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("SSCAN"))
  args.push(text(key))
  args.push(text(cursor))
  args
}

///|
pub const CMD_SSCAN : String = "SSCAN"

///|
pub fn args_strlen(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("STRLEN"))
  args.push(text(key))
  args
}

///|
pub const CMD_STRLEN : String = "STRLEN"

///|
pub fn args_ttl(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("TTL"))
  args.push(text(key))
  args
}

///|
pub const CMD_TTL : String = "TTL"

///|
pub fn args_zadd(key : String, members : Array[(Double, String)]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("ZADD"))
  args.push(text(key))
  for pair in members {
    args.push(float(pair.0))
    args.push(text(pair.1))
  }
  args
}

///|
pub const CMD_ZADD : String = "ZADD"

///|
pub fn args_zcard(key : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("ZCARD"))
  args.push(text(key))
  args
}

///|
pub const CMD_ZCARD : String = "ZCARD"

///|
pub fn args_zrange(key : String, start : Int64, stop : Int64) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("ZRANGE"))
  args.push(text(key))
  args.push(int(start))
  args.push(int(stop))
  args
}

///|
pub const CMD_ZRANGE : String = "ZRANGE"

///|
pub fn args_zrem(key : String, members : Array[String]) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("ZREM"))
  args.push(text(key))
  for item in members {
    args.push(text(item))
  }
  args
}

///|
pub const CMD_ZREM : String = "ZREM"

///|
pub fn args_zscore(key : String, member_name : String) -> Array[Arg] {
  let args : Array[Arg] = []
  args.push(text("ZSCORE"))
  args.push(text(key))
  args.push(text(member_name))
  args
}

///|
pub const CMD_ZSCORE : String = "ZSCORE"
