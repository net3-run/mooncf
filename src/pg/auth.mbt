///|
/// PostgreSQL authentication messages: cleartext, MD5 and SCRAM-SHA-256.

///|
const AUTH_MECHANISM : String = "SCRAM-SHA-256"

///|
const MAX_SCRAM_ITERATIONS : Int32 = 100000

///|
pub fn password_message(password : String) -> Bytes {
  let pass_bytes = @utf8.encode(password)
  let buf = @buffer.Buffer()
  buf.write_bytesview(pass_bytes)
  buf.write_byte(b'\x00')
  encode_frame(b'p', buf.to_bytes())
}

///|
pub fn md5_password_message(password : String, user : String, salt : BytesView) -> Bytes {
  let inner = @crypto.md5_hex(@utf8.encode(password + user))
  let buf = @buffer.Buffer()
  buf.write_bytesview(@utf8.encode(inner))
  buf.write_bytesview(salt)
  let outer = @crypto.md5_hex(buf.to_bytes())
  let out = @buffer.Buffer()
  out.write_bytesview(@utf8.encode("md5" + outer))
  out.write_byte(b'\x00')
  encode_frame(b'p', out.to_bytes())
}

///|
pub fn sasl_initial_response(client_first : String) -> Bytes {
  let mechanism = @utf8.encode(AUTH_MECHANISM)
  let first = @utf8.encode(client_first)
  let buf = @buffer.Buffer()
  buf.write_bytesview(mechanism)
  buf.write_byte(b'\x00')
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
  for i = 0; i < n; i = i + 1 {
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
    match part.strip_prefix("r=") {
      Some(v) => nonce = Some(v.to_owned())
      None => ()
    }
    match part.strip_prefix("s=") {
      Some(v) => salt = Some(v.to_owned())
      None => ()
    }
    match part.strip_prefix("i=") {
      Some(v) => {
        let text = v.to_owned()
        iterations = try {
          Some(@string.parse_int(text))
        } catch {
          _ => raise PgProtocolError("invalid SCRAM iteration count")
        }
      }
      None => ()
    }
    match part.strip_prefix("m=") {
      Some(_) => raise PgProtocolError("unsupported SCRAM mandatory extension")
      None => ()
    }
  }
  match (nonce, salt, iterations) {
    (Some(n), Some(s), Some(i)) => {
      if i <= 0 || i > MAX_SCRAM_ITERATIONS {
        raise PgProtocolError("invalid SCRAM iteration count: " + i.to_string())
      }
      { nonce: n, salt: s, iterations: i }
    }
    _ => raise PgProtocolError("incomplete SCRAM server-first message")
  }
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
  let nonce_bytes = @crypto.random_bytes(18)
  let nonce = @codec.base64_encode(nonce_bytes)
  let client_first_bare = "n=,r=" + nonce
  let client_first = "n,," + client_first_bare
  let frame = sasl_initial_response(client_first)
  (
    {
      password,
      nonce,
      client_first_bare,
      expected_server_signature: None,
    },
    frame,
  )
}

///|
pub fn ScramClient::reply(self : ScramClient, server_first : String) -> Bytes raise PgProtocolError {
  let attrs = parse_scram_attrs(server_first)
  if !attrs.nonce.has_prefix(self.nonce) || attrs.nonce.length() == self.nonce.length() {
    raise PgProtocolError("invalid SCRAM server nonce")
  }
  let salt = try {
    @codec.base64_decode(attrs.salt)
  } catch {
    @codec.CodecError(msg) => raise PgProtocolError(msg)
  }
  let password = @crypto.normalize_password(self.password)
  let salted = @crypto.pbkdf2_sha256(@utf8.encode(password), salt, attrs.iterations)
  let client_key = @crypto.hmac_sha256(salted, @utf8.encode("Client Key"))
  let stored_key = @crypto.sha256(client_key)
  let client_final_without_proof = "c=biws,r=" + attrs.nonce
  let auth_message = self.client_first_bare +
    "," +
    server_first +
    "," +
    client_final_without_proof
  let client_signature = @crypto.hmac_sha256(stored_key, @utf8.encode(auth_message))
  let proof = bytes_xor(client_key, client_signature)
  let server_key = @crypto.hmac_sha256(salted, @utf8.encode("Server Key"))
  let expected = @crypto.hmac_sha256(server_key, @utf8.encode(auth_message))
  self.expected_server_signature = Some(expected)
  let client_final = client_final_without_proof + ",p=" + @codec.base64_encode(proof)
  sasl_final_response(client_final)
}

///|
pub fn ScramClient::verify(self : ScramClient, server_final : String) -> Bool raise PgProtocolError {
  if server_final.has_prefix("e=") {
    raise PgProtocolError("SCRAM server error: " + server_final)
  }
  let encoded = match server_final.strip_prefix("v=") {
    Some(v) => v.to_owned()
    None => raise PgProtocolError("invalid SCRAM server-final message")
  }
  let actual = try {
    @codec.base64_decode(encoded)
  } catch {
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
