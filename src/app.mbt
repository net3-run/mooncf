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
