///|
fn format_pg_error(err : @pg.PgClientError) -> String {
  match err {
    @pg.PgServerError(server) =>
      "PG_SERVER_ERROR: \{server.message} (\{server.code})"
    @pg.PgAuthError(msg) => "PG_AUTH_ERROR: \{msg}"
    @pg.PgTransportError(msg) => "PG_TRANSPORT_ERROR: \{msg}"
    @pg.PgProtocolFailure(msg) => "PG_PROTOCOL_ERROR: \{msg}"
  }
}

///|
pub fn pg_version(
  host : String,
  port : Int32,
  database : String,
  user : String,
  password : String,
  tls_mode : Int32,
) -> String {
  let client = @pg.connect(
    host,
    port~,
    database~,
    user=Some(user),
    password=Some(password),
    tls=@socket.TlsMode::from_int(tls_mode),
    connect_timeout_ms=5000,
    timeout_ms=5000,
    application_name=Some("mooncf-demo"),
  ) catch {
    err => return format_pg_error(err)
  }
  defer client.close()
  try {
    match client.query_scalar("SELECT version()") {
      Some(value) => value.as_text().unwrap_or("<null>")
      None => "<nil>"
    }
  } catch {
    err => format_pg_error(err)
  }
}
