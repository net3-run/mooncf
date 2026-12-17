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
#derive(Eq, Debug)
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
pub fn TlsMode::from_int(value : Int32) -> TlsMode {
  match value {
    1 => On
    2 => StartTls
    _ => Off
  }
}

///|
/// Protocol-neutral byte stream. Implementations may suspend under JSPI.
pub(open) trait Transport {
  fn write(Self, BytesView) -> Int32 raise SocketError
  fn read(Self) -> Bytes? raise SocketError
  fn start_tls(Self) -> Unit raise SocketError
  fn close(Self) -> Unit
  fn is_closed(Self) -> Bool
  fn set_timeout(Self, Int32) -> Unit
}
