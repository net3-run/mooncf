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
  @demo.ping(host, port, timeout_ms)
}

///|
#export_name("valkey_kv_demo")
pub fn valkey_kv_demo(host : String, port : Int32, key : String) -> String {
  @demo.kv(host, port, key)
}

///|
#export_name("valkey_collections_demo")
pub fn valkey_collections_demo(host : String, port : Int32, key : String) -> String {
  @demo.collections(host, port, key)
}

///|
#export_name("valkey_pipeline_demo")
pub fn valkey_pipeline_demo(host : String, port : Int32, key : String) -> String {
  @demo.pipeline(host, port, key)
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
  @demo.query(host, port, database, user, password, tls_mode)
}

///|
#export_name("cache_demo")
pub fn cache_demo(
  redis_host : String,
  redis_port : Int32,
  pg_host : String,
  pg_port : Int32,
  database : String,
  user : String,
  password : String,
  tls_mode : Int32,
  key : String,
) -> String {
  @demo.cache_aside(
    redis_host,
    redis_port,
    pg_host,
    pg_port,
    database,
    user,
    password,
    tls_mode,
    key,
  )
}
