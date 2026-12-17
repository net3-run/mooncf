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
