///|
/// Opaque JS handle owned by src/worker/socket.js.
#external
pub type Handle

///|
fn host_socket_connect(
  host : String,
  port : Int32,
  mode : Int32,
  timeout_ms : Int32,
) -> Handle = "env" "socket_connect"

///|
fn host_socket_write(handle : Handle, data : String) -> Int32 = "env" "socket_write"

///|
fn host_socket_read(handle : Handle) -> String = "env" "socket_read"

///|
fn host_socket_start_tls(handle : Handle) -> Int32 = "env" "socket_start_tls"

///|
fn host_socket_close(handle : Handle) -> Unit = "env" "socket_close"

///|
fn host_socket_set_timeout(handle : Handle, timeout_ms : Int32) -> Unit = "env" "socket_set_timeout"

///|
fn host_socket_error(handle : Handle) -> String = "env" "socket_error"

///|
pub struct CfTransport {
  priv handle : Handle
  priv mut closed : Bool
}

///|
pub fn CfTransport::connect(
  host : String,
  port : Int32,
  mode~ : TlsMode = Off,
  timeout_ms~ : Int32 = 0,
) -> CfTransport raise SocketError {
  let handle = host_socket_connect(host, port, mode.to_int(), timeout_ms)
  let error = host_socket_error(handle)
  if error != "" {
    host_socket_close(handle)
    raise SocketError(error)
  }
  { handle, closed: false, }
}

///|
pub fn CfTransport::handle(self : CfTransport) -> Handle {
  self.handle
}

///|
pub impl Transport for CfTransport with fn write(self, data) {
  if self.closed {
    raise SocketError("socket closed")
  }
  let chars = bytes_to_latin1(data)
  let written = host_socket_write(self.handle, chars)
  if written < 0 {
    raise SocketError(host_socket_error(self.handle))
  }
  written
}

///|
pub impl Transport for CfTransport with fn read(self) {
  if self.closed {
    return None
  }
  let chars = host_socket_read(self.handle)
  if chars == "" {
    let error = host_socket_error(self.handle)
    if error != "" {
      raise SocketError(error)
    }
    self.closed = true
    return None
  }
  Some(latin1_to_bytes(chars))
}

///|
pub impl Transport for CfTransport with fn start_tls(self) {
  if self.closed {
    raise SocketError("socket closed")
  }
  let result = host_socket_start_tls(self.handle)
  if result < 0 {
    raise SocketError(host_socket_error(self.handle))
  }
}

///|
pub impl Transport for CfTransport with fn close(self) {
  if !self.closed {
    host_socket_close(self.handle)
    self.closed = true
  }
}

///|
pub impl Transport for CfTransport with fn is_closed(self) {
  self.closed
}

///|
pub impl Transport for CfTransport with fn set_timeout(self, timeout_ms) {
  host_socket_set_timeout(self.handle, timeout_ms)
}

///|
pub fn connect(
  host : String,
  port : Int32,
  mode~ : TlsMode = Off,
  timeout_ms~ : Int32 = 0,
) -> CfTransport raise SocketError {
  CfTransport::connect(host, port, mode~, timeout_ms~)
}

///|
pub fn CfTransport::write(
  self : CfTransport,
  data : BytesView,
) -> Int32 raise SocketError {
  Transport::write(self, data)
}

///|
pub fn CfTransport::read(self : CfTransport) -> Bytes? raise SocketError {
  Transport::read(self)
}

///|
pub fn CfTransport::start_tls(self : CfTransport) -> Unit raise SocketError {
  Transport::start_tls(self)
}

///|
pub fn CfTransport::set_timeout(self : CfTransport, timeout_ms : Int32) -> Unit {
  Transport::set_timeout(self, timeout_ms)
}

///|
pub fn CfTransport::close(self : CfTransport) -> Unit {
  Transport::close(self)
}

///|
pub fn CfTransport::is_closed(self : CfTransport) -> Bool {
  Transport::is_closed(self)
}
