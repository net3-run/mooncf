///|
/// Encoding and decoding failures shared by all protocol packages.

///|
pub suberror CodecError {
  CodecError(String)
}

///|
pub fn CodecError::message(self : CodecError) -> String {
  match self {
    CodecError(msg) => msg
  }
}
