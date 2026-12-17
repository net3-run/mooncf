///|
#export_name("hello")
pub fn hello(name : String) -> String {
  @text.hello(name)
}

///|
#export_name("analyze")
pub fn analyze(text : String) -> String {
  @text.analyze(text)
}

///|
#export_name("fetch_summary")
pub fn fetch_summary(path : String) -> String {
  @fetch.summarize(path)
}

///|
#export_name("tcp_exchange")
pub fn tcp_exchange(host : String, port : Int32, request : String) -> String {
  @tcp.exchange(host, port, request)
}

///|
#export_name("valkey_ping")
pub fn valkey_ping(host : String, port : Int32, timeout_ms : Int32) -> String {
  @rt.run_noraise(() => {
    let client = @valkey.connect(host, port=port, timeout_ms=timeout_ms) catch {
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
#export_name("valkey_kv_demo")
pub fn valkey_kv_demo(host : String, port : Int32, key : String) -> String {
  @rt.run_noraise(() => {
    let client = @valkey.connect(host, port=port, timeout_ms=3000) catch {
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
#export_name("valkey_collections_demo")
pub fn valkey_collections_demo(host : String, port : Int32, key : String) -> String {
  @rt.run_noraise(() => {
    let client = @valkey.connect(host, port=port, timeout_ms=3000) catch {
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
      let scan = @valkey.scan(client, "0", pattern=Some(key + ":*"))
      let (scan_cursor, scan_keys) = scan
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
      "|scan_cursor=" + scan_cursor +
      "|scan_keys=" + scan_rounds.to_string()
    } catch {
      @valkey.ValkeyError(msg) => "VALKEY_ERROR: " + msg
    }
  })
}

///|
#export_name("valkey_pipeline_demo")
pub fn valkey_pipeline_demo(host : String, port : Int32, key : String) -> String {
  @rt.run_noraise(() => {
    let client = @valkey.connect(host, port=port, timeout_ms=3000) catch {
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
fn pg_value_text(value : @pg.PgValue) -> String {
  match value.as_text() {
    Some(text) => text
    None => "<null>"
  }
}

///|
#export_name("pg_demo")
pub fn pg_demo(
  host : String,
  port : Int32,
  database : String,
  user : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @rt.run_noraise(() => {
    let mode = if tls_mode == 1 {
      @socket.TlsMode::StartTls
    } else if tls_mode == 2 {
      @socket.TlsMode::On
    } else {
      @socket.TlsMode::Off
    }
    let client = @pg.connect(
      host,
      port=port,
      database=database,
      user=Some(user),
      password=Some(password),
      tls=mode,
      connect_timeout_ms=5000,
      timeout_ms=5000,
      application_name=Some("mooncf-demo"),
    ) catch {
      @pg.PgServerError(err) => return "PG_SERVER_ERROR: " + err.message + " (" + err.code + ")"
      @pg.PgAuthError(msg) => return "PG_AUTH_ERROR: " + msg
      @pg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: " + msg
    }
    defer client.close()
    let response = try {
      let result = client.query(
        "SELECT $1::text AS greeting, $2::int AS n, $3::bool AS flag, $4::bytea AS data, NULL::text AS empty, $5::float8 AS score",
        params=[
          @pg.text("你好"),
          @pg.int(42L),
          @pg.boolean(true),
          @pg.bytes(b"\x00\xff"),
          @pg.float(3.5),
        ],
      )
      let row_text = if result.rows.length() == 1 {
        let row = result.rows[0]
        let greeting = pg_value_text(row[0])
        let n = match row[1].as_int() {
          Some(v) => v.to_string()
          None => "<nil>"
        }
        let flag = match row[2].as_bool() {
          Some(v) => v.to_string()
          None => "<nil>"
        }
        let data_len = match row[3].as_bytes() {
          Some(bytes) => bytes.length().to_string()
          None => "<nil>"
        }
        let data_hex = match row[3].as_bytes() {
          Some(bytes) => @pg.hex_encode(bytes)
          None => "<nil>"
        }
        let empty = row[4].is_null().to_string()
        let score = match row[5].as_float() {
          Some(v) => v.to_string()
          None => "<nil>"
        }
        greeting + "|n=" + n + "|flag=" + flag + "|data_len=" + data_len + "|data=" + data_hex + "|empty=" + empty + "|score=" + score
      } else {
        "rows=" + result.rows.length().to_string()
      }
      let _ = client.exec("DROP TABLE IF EXISTS mooncf_demo")
      let _ = client.exec("CREATE TEMP TABLE mooncf_demo (id int, name text)")
      client.begin()
      let inserted = client.exec(
        "INSERT INTO mooncf_demo (id, name) VALUES ($1, $2)",
        params=[@pg.int(1L), @pg.text("rolled")],
      )
      client.rollback()
      let after_rollback = match client.query_scalar("SELECT count(*) FROM mooncf_demo") {
        Some(v) => pg_value_text(v)
        None => "<nil>"
      }
      client.begin()
      let _ = client.exec(
        "INSERT INTO mooncf_demo (id, name) VALUES ($1, $2)",
        params=[@pg.int(2L), @pg.text("kept")],
      )
      let _ = client.exec(
        "INSERT INTO mooncf_demo (id, name) VALUES ($1, $2)",
        params=[@pg.int(3L), @pg.text("also kept")],
      )
      client.commit()
      let after_commit = match client.query_scalar("SELECT count(*) FROM mooncf_demo") {
        Some(v) => pg_value_text(v)
        None => "<nil>"
      }
      let error_info = try {
        let _ = client.query("SELECT * FROM no_such_table_mooncf")
        "none"
      } catch {
        @pg.PgServerError(err) => err.code + ":" + err.message
        _ => "other"
      }
      "row=" + row_text +
      "|inserted=" + inserted.to_string() +
      "|after_rollback=" + after_rollback +
      "|after_commit=" + after_commit +
      "|error=" + error_info +
      "|server_version=" + client.server_parameter("server_version").unwrap_or("<nil>")
    } catch {
      @pg.PgServerError(err) => "PG_SERVER_ERROR: " + err.message + " (" + err.code + ")"
      @pg.PgAuthError(msg) => "PG_AUTH_ERROR: " + msg
      @pg.PgTransportError(msg) => "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => "PG_PROTOCOL_ERROR: " + msg
    }
    response
  })
}
