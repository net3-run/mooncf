///|
pub suberror SocketError {
  SocketError(String)
}

///|
pub fn SocketError::message(self : SocketError) -> String {
  match self {
    SocketError(msg) => msg
  }
}

///|
pub(all) enum TlsMode {
  Off
  On
  StartTls
}

///|
pub fn TlsMode::to_int(self : TlsMode) -> Int32 {
  match self {
    Off => 0
    On => 1
    StartTls => 2
  }
}

///|
/// Protocol-neutral byte stream. Implementations may suspend under JSPI.
pub(open) trait Transport {
  write(Self, BytesView) -> Int32 raise SocketError
  read(Self) -> Bytes? raise SocketError
  start_tls(Self) -> Unit raise SocketError
  close(Self) -> Unit
  is_closed(Self) -> Bool
  set_timeout(Self, Int32) -> Unit
}
