///|
/// Legacy text exchange built on the reusable binary Transport layer.
pub fn exchange(host : String, port : Int32, request : String) -> String {
  let transport = @socket.connect(host, port) catch {
    @socket.SocketError(msg) => return "TCP_ERROR: " + msg
  }
  defer transport.close()
  let response = try {
    let request_bytes = @utf8.encode(request)
    let written = transport.write(request_bytes)
    if written != request_bytes.length() {
      return "TCP_ERROR: short write"
    }
    let chunks = []
    while true {
      match transport.read() {
        Some(chunk) => chunks.push(chunk)
        None => break
      }
    }
    let buf = @buffer.Buffer()
    for chunk in chunks {
      buf.write_bytesview(chunk)
    }
    let merged = buf.to_bytes()
    let text = @utf8.decode_lossy(merged)
    let size = text.length()
    let preview = text.clamped_view(start=0, end=64).to_owned()
    "moonbit-tcp(" + preview + ") size=" + size.to_string()
  } catch {
    @socket.SocketError(msg) => "TCP_ERROR: " + msg
  }
  response
}
