///|
async fn connect_client(
  host : String,
  port : Int32,
  timeout_ms : Int32,
  username : String,
  password : String,
  tls_mode : Int32,
) -> @valkey.Client raise @valkey.ValkeyError {
  let mode = if tls_mode == 1 {
    @socket.TlsMode::StartTls
  } else if tls_mode == 2 {
    @socket.TlsMode::On
  } else {
    @socket.TlsMode::Off
  }
  let user = if username == "" { None } else { Some(username) }
  let pass = if password == "" { None } else { Some(password) }
  @valkey.connect(
    host,
    port=port,
    username=user,
    password=pass,
    tls=mode,
    timeout_ms=timeout_ms,
  )
}

///|
pub fn ping(
  host : String,
  port : Int32,
  timeout_ms : Int32,
  username : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @rt.run_noraise(() => {
    let client = connect_client(host, port, timeout_ms, username, password, tls_mode) catch {
      @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
    }
    defer client.close()
    let resp = client.cmd_text(["PING"]) catch {
      @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
    }
    match resp.as_text() {
      Some(text) => text
      None => "UNEXPECTED_REPLY"
    }
  })
}

///|
pub fn kv(
  host : String,
  port : Int32,
  key : String,
  username : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @rt.run_noraise(() => {
    let client = connect_client(host, port, 3000, username, password, tls_mode) catch {
      @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
    }
    defer client.close()
    try {
      let args = [key, key + ":n"]
      let _ = @valkey.del(client, args)
      let _ = @valkey.set(client, key, "hello 你好", ex=Some(60L))
      let got = @valkey.get(client, key) catch { _ => None }
      let got_text = match got { Some(v) => v; None => "<nil>" }
      let count = @valkey.incr(client, key + ":n")
      let count2 = @valkey.incr_by(client, key + ":n", 41L)
      let ttl = @valkey.ttl(client, key)
      let ok = @valkey.setnx(client, key, "ignored")
      let _ = @valkey.mset(client, [(key + ":a", "1"), (key + ":b", "2")])
      let values = @valkey.mget(client, [key + ":a", key + ":b", key + ":missing"])
      let values_text : Array[String] = []
      for v in values {
        values_text.push(match v { Some(s) => s; None => "<nil>" })
      }
      let deleted = @valkey.del_one(client, key)
      "get=" + got_text +
      "|incr=" + count.to_string() +
      "|incrby=" + count2.to_string() +
      "|ttl_positive=" + (ttl > 0L).to_string() +
      "|setnx=" + ok.to_string() +
      "|mget=" + values_text.join(",") +
      "|del=" + deleted.to_string()
    } catch {
      @valkey.ValkeyError(msg) => "VALKEY_ERROR: " + msg
    }
  })
}

///|
pub fn collections(
  host : String,
  port : Int32,
  key : String,
  username : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @rt.run_noraise(() => {
    let client = connect_client(host, port, 3000, username, password, tls_mode) catch {
      @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
    }
    defer client.close()
    try {
      let _ = @valkey.del(client, [key, key + ":h", key + ":l", key + ":s", key + ":z"])
      let hset = @valkey.hset(client, key + ":h", [("f1", "v1"), ("f2", "v2")])
      let hget = @valkey.hget(client, key + ":h", "f1") catch { _ => None }
      let all = @valkey.hgetall(client, key + ":h")
      let hinc = @valkey.hincrby(client, key + ":h", "n", 3L)
      let hlen = @valkey.hlen(client, key + ":h")
      let _ = @valkey.rpush(client, key + ":l", ["a", "b", "c"])
      let range = @valkey.lrange(client, key + ":l", 0L, -1L)
      let popped = @valkey.lpop(client, key + ":l") catch { _ => None }
      let llen = @valkey.llen(client, key + ":l")
      let sadd = @valkey.sadd(client, key + ":s", ["x", "y", "x"])
      let ismem = @valkey.sismember(client, key + ":s", "x")
      let members = @valkey.smembers(client, key + ":s")
      let scard = @valkey.scard(client, key + ":s")
      let zadd = @valkey.zadd(client, key + ":z", [(1.5, "one"), (2.5, "two")])
      let zr = @valkey.zrange(client, key + ":z", 0L, -1L)
      let zws = @valkey.zrange_with_scores(client, key + ":z", 0L, -1L)
      let zscore = @valkey.zscore(client, key + ":z", "two") catch { _ => None }
      let zcard = @valkey.zcard(client, key + ":z")
      let zr_text : Array[String] = []
      for pair in zws {
        zr_text.push(pair.0 + "=" + pair.1.to_string())
      }
      let scan_keys = @valkey.scan_all(client, pattern=Some(key + ":*"), count=Some(100L))
      let _ = @valkey.hset(client, key + ":h", [("f2", "v2b")])
      let _ = @valkey.hexists(client, key + ":h", "f2")
      let _ = @valkey.hdel(client, key + ":h", ["f2"])
      let _ = @valkey.hvals(client, key + ":h")
      let _ = @valkey.srem(client, key + ":s", ["y"])
      let _ = @valkey.zrem(client, key + ":z", ["one"])
      let scan_rounds = scan_keys.length()
      "hset=" + hset.to_string() +
      "|hget=" + (match hget { Some(v) => v; None => "<nil>" }) +
      "|hgetall=" + all.get("f1").unwrap_or("<nil>") + "," + all.get("f2").unwrap_or("<nil>") +
      "|hinc=" + hinc.to_string() +
      "|hlen=" + hlen.to_string() +
      "|lrange=" + range.join(",") +
      "|lpop=" + (match popped { Some(v) => v; None => "<nil>" }) +
      "|llen=" + llen.to_string() +
      "|sadd=" + sadd.to_string() +
      "|sismember=" + ismem.to_string() +
      "|smembers_n=" + members.length().to_string() +
      "|scard=" + scard.to_string() +
      "|zadd=" + zadd.to_string() +
      "|zrange=" + zr.join(",") +
      "|zws=" + zr_text.join(",") +
      "|zscore=" + (match zscore { Some(v) => v.to_string(); None => "<nil>" }) +
      "|zcard=" + zcard.to_string() +
      "|scan_all=" + scan_rounds.to_string()
    } catch {
      @valkey.ValkeyError(msg) => "VALKEY_ERROR: " + msg
    }
  })
}

///|
pub fn pipeline(
  host : String,
  port : Int32,
  key : String,
  username : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @rt.run_noraise(() => {
    let client = connect_client(host, port, 3000, username, password, tls_mode) catch {
      @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
    }
    defer client.close()
    try {
      let _ = @valkey.del(client, [key, key + ":tx"])
      let replies = @valkey.pipeline(client, [
        [@valkey.text("SET"), @valkey.text(key), @valkey.int(7L)],
        [@valkey.text("INCR"), @valkey.text(key)],
        [@valkey.text("GET"), @valkey.text(key)],
      ])
      let pipeline_ok = replies.length() == 3
      let pipeline_get = match replies[2].as_text() { Some(text) => text; None => "<nil>" }
      let tx = @valkey.transaction(client, [
        [@valkey.text("SET"), @valkey.text(key + ":tx"), @valkey.text("a")],
        [@valkey.text("APPEND"), @valkey.text(key + ":tx"), @valkey.text("b")],
        [@valkey.text("GET"), @valkey.text(key + ":tx")],
      ])
      let tx_get = if tx.length() == 3 {
        match tx[2].as_text() {
          Some(text) => text
          None => "<nil>"
        }
      } else {
        "<nil>"
      }
      let _ = @valkey.multi(client)
      let _ = client.cmd_text(["SET", key + ":tx", "manual"])
      let executed = @valkey.exec(client)
      let manual_ok = match executed { Some(_) => true; None => false }
      let _ = @valkey.multi(client)
      let _ = client.cmd_text(["SET", key + ":tx", "rolled"])
      let discarded = @valkey.discard(client)
      let after_discard = @valkey.get(client, key + ":tx") catch { _ => None }
      "pipeline_ok=" + pipeline_ok.to_string() +
      "|pipeline_get=" + pipeline_get +
      "|tx_len=" + tx.length().to_string() +
      "|tx_get=" + tx_get +
      "|exec_ok=" + manual_ok.to_string() +
      "|discard=" + discarded.to_string() +
      "|after_discard=" + (match after_discard { Some(v) => v; None => "<nil>" })
    } catch {
      @valkey.ValkeyError(msg) => "VALKEY_ERROR: " + msg
    }
  })
}

///|
pub fn valkey_version(
  host : String,
  port : Int32,
  username : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @rt.run_noraise(() => {
    let client = connect_client(host, port, 3000, username, password, tls_mode) catch {
      @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
    }
    defer client.close()
    let resp = client.cmd_text(["INFO", "server"]) catch {
      @valkey.ValkeyError(msg) => return "VALKEY_ERROR: " + msg
    }
    match resp.as_bytes() {
      Some(bytes) => @utf8.decode_lossy(bytes)
      None => match resp.as_text() {
        Some(text) => text
        None => "UNEXPECTED_REPLY"
      }
    }
  })
}
