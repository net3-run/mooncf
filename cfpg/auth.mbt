///|
/// PostgreSQL authentication messages: cleartext, MD5 and SCRAM-SHA-256.

///|
const AUTH_MECHANISM : String = "SCRAM-SHA-256"

///|
const MAX_SCRAM_ITERATIONS : Int32 = 100000

///|
pub fn password_message(password : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=password.length() + 1)
  write_cstring(buf, password)
  encode_frame(b'p', buf.to_bytes())
}

///|
pub fn md5_password_message(
  password : String,
  user : String,
  salt : BytesView,
) -> Bytes {
  let inner = @crypto.md5_hex(@utf8.encode(password + user))
  let buf = @buffer.Buffer(capacity=inner.length() + salt.length())
  buf.write_string_utf8(inner)
  buf.write_bytesview(salt)
  let outer = @crypto.md5_hex(buf.to_bytes())
  let out = @buffer.Buffer(capacity=4 + outer.length())
  out.write_string_utf8("md5")
  write_cstring(out, outer)
  encode_frame(b'p', out.to_bytes())
}

///|
pub fn sasl_initial_response(client_first : String) -> Bytes {
  let first = @utf8.encode(client_first)
  let buf = @buffer.Buffer(
    capacity=AUTH_MECHANISM.length() + 5 + first.length(),
  )
  write_cstring(buf, AUTH_MECHANISM)
  buf.write_int_be(first.length())
  buf.write_bytesview(first)
  encode_frame(b'p', buf.to_bytes())
}

///|
pub fn sasl_final_response(client_final : String) -> Bytes {
  encode_frame(b'p', @utf8.encode(client_final))
}

///|
fn bytes_xor(a : Bytes, b : Bytes) -> Bytes {
  Bytes::makei(a.length(), i => (a[i].to_int() ^ b[i].to_int()).to_byte())
}

///|
fn constant_time_equal(a : Bytes, b : Bytes) -> Bool {
  let mut diff = a.length() ^ b.length()
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  for i in 0..<n {
    diff = diff | (a[i].to_int() ^ b[i].to_int())
  }
  diff == 0
}

///|
priv struct ScramAttrs {
  nonce : String
  salt : String
  iterations : Int32
}

///|
fn parse_scram_attrs(message : String) -> ScramAttrs raise PgProtocolError {
  let mut nonce : String? = None
  let mut salt : String? = None
  let mut iterations : Int32? = None
  for part in message.split(",") {
    if part.strip_prefix("r=") is Some(v) {
      nonce = Some(v.to_owned())
    } else if part.strip_prefix("s=") is Some(v) {
      salt = Some(v.to_owned())
    } else if part.strip_prefix("i=") is Some(v) {
      iterations = Some(
        @string.parse_int(v.to_owned()) catch {
          _ => raise PgProtocolError("invalid SCRAM iteration count")
        },
      )
    } else if part.strip_prefix("m=") is Some(_) {
      raise PgProtocolError("unsupported SCRAM mandatory extension")
    }
  }
  guard (nonce, salt, iterations) is (Some(n), Some(s), Some(i)) else {
    raise PgProtocolError("incomplete SCRAM server-first message")
  }
  if i <= 0 || i > MAX_SCRAM_ITERATIONS {
    raise PgProtocolError("invalid SCRAM iteration count: \{i}")
  }
  { nonce: n, salt: s, iterations: i, }
}

///|
pub struct ScramClient {
  priv password : String
  priv nonce : String
  priv client_first_bare : String
  priv mut expected_server_signature : Bytes?
}

///|
pub fn ScramClient::start(password : String) -> (ScramClient, Bytes) {
  let nonce = @codec.base64_encode(@crypto.random_bytes(18))
  let client_first_bare = "n=,r=" + nonce
  let frame = sasl_initial_response("n,," + client_first_bare)
  (
    { password, nonce, client_first_bare, expected_server_signature: None, },
    frame,
  )
}

///|
pub fn ScramClient::reply(
  self : ScramClient,
  server_first : String,
) -> Bytes raise PgProtocolError {
  let attrs = parse_scram_attrs(server_first)
  if !attrs.nonce.has_prefix(self.nonce) ||
    attrs.nonce.length() == self.nonce.length() {
    raise PgProtocolError("invalid SCRAM server nonce")
  }
  let salt = @codec.base64_decode(attrs.salt) catch {
    @codec.CodecError(msg) => raise PgProtocolError(msg)
  }
  let password = @crypto.normalize_password(self.password)
  let salted = @crypto.pbkdf2_sha256(
    @utf8.encode(password),
    salt,
    attrs.iterations,
  )
  let client_key = @crypto.hmac_sha256(salted, @utf8.encode("Client Key"))
  let stored_key = @crypto.sha256(client_key)
  let client_final_without_proof = "c=biws,r=" + attrs.nonce
  let auth_message = self.client_first_bare +
    "," +
    server_first +
    "," +
    client_final_without_proof
  let client_signature = @crypto.hmac_sha256(
    stored_key,
    @utf8.encode(auth_message),
  )
  let proof = bytes_xor(client_key, client_signature)
  let server_key = @crypto.hmac_sha256(salted, @utf8.encode("Server Key"))
  let expected = @crypto.hmac_sha256(server_key, @utf8.encode(auth_message))
  self.expected_server_signature = Some(expected)
  let client_final = client_final_without_proof +
    ",p=" +
    @codec.base64_encode(proof)
  sasl_final_response(client_final)
}

///|
pub fn ScramClient::verify(
  self : ScramClient,
  server_final : String,
) -> Bool raise PgProtocolError {
  if server_final.has_prefix("e=") {
    raise PgProtocolError("SCRAM server error: " + server_final)
  }
  guard server_final.strip_prefix("v=") is Some(v) else {
    raise PgProtocolError("invalid SCRAM server-final message")
  }
  let actual = @codec.base64_decode(v.to_owned()) catch {
    @codec.CodecError(msg) => raise PgProtocolError(msg)
  }
  match self.expected_server_signature {
    Some(expected) => constant_time_equal(expected, actual)
    None => raise PgProtocolError("SCRAM server signature before client proof")
  }
}

///|
pub fn constant_time_compare(a : Bytes, b : Bytes) -> Bool {
  constant_time_equal(a, b)
}
