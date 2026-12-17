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
