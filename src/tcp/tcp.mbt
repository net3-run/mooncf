///|
/// Imported async host TCP exchange. The host wraps this with
/// WebAssembly.Suspending and uses Cloudflare Workers `connect()` to open a
/// TCP socket, write the request, read the response, and close the socket.
fn host_tcp(host : String, port : Int32, request : String) -> String = "env" "tcp"

///|
pub fn exchange(host : String, port : Int32, request : String) -> String {
  let response = host_tcp(host, port, request)
  let size = response.length()
  let preview = response.clamped_view(start=0, end=64).to_owned()
  "moonbit-tcp(" + preview + ") size=" + size.to_string()
}
