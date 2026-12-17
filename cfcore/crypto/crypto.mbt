///|
/// Host WebCrypto bridge. Inputs and outputs are binary strings with one byte
/// per UTF-16 code unit.

///|
fn host_crypto_random(length : Int32) -> String = "env" "crypto_random"

///|
fn host_crypto_sha256(data : String) -> String = "env" "crypto_sha256"

///|
fn host_crypto_hmac_sha256(key : String, data : String) -> String = "env" "crypto_hmac_sha256"

///|
fn host_crypto_pbkdf2_sha256(
  password : String,
  salt : String,
  iterations : Int32,
) -> String = "env" "crypto_pbkdf2_sha256"

///|
fn host_crypto_normalize(text : String) -> String = "env" "crypto_normalize"

///|
pub fn random_bytes(length : Int32) -> Bytes {
  @socket.latin1_to_bytes(host_crypto_random(length))
}

///|
pub fn sha256(data : BytesView) -> Bytes {
  @socket.latin1_to_bytes(host_crypto_sha256(@socket.bytes_to_latin1(data)))
}

///|
pub fn hmac_sha256(key : BytesView, data : BytesView) -> Bytes {
  @socket.latin1_to_bytes(
    host_crypto_hmac_sha256(
      @socket.bytes_to_latin1(key),
      @socket.bytes_to_latin1(data),
    ),
  )
}

///|
pub fn pbkdf2_sha256(
  password : BytesView,
  salt : BytesView,
  iterations : Int32,
) -> Bytes {
  @socket.latin1_to_bytes(
    host_crypto_pbkdf2_sha256(
      @socket.bytes_to_latin1(password),
      @socket.bytes_to_latin1(salt),
      iterations,
    ),
  )
}

///|
pub fn normalize_password(text : String) -> String {
  host_crypto_normalize(text)
}
