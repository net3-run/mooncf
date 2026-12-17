///|
pub fn valkey_version(
  host : String,
  port : Int32,
  username : String,
  password : String,
  tls_mode : Int32,
) -> String {
  let user = if username == "" { None } else { Some(username) }
  let pass = if password == "" { None } else { Some(password) }
  let client = @valkey.connect(
    host,
    port~,
    username=user,
    password=pass,
    tls=@socket.TlsMode::from_int(tls_mode),
    timeout_ms=3000,
  ) catch {
    @valkey.ValkeyError(msg) => return "VALKEY_ERROR: \{msg}"
  }
  defer client.close()
  let resp = client.cmd_text(["INFO", "server"]) catch {
    @valkey.ValkeyError(msg) => return "VALKEY_ERROR: \{msg}"
  }
  resp.as_text().unwrap_or("UNEXPECTED_REPLY")
}
