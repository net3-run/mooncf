///|
/// Cache-aside demo: read Valkey, fall back to PostgreSQL, then write back.

///|
pub fn cache_aside(
  redis_host : String,
  redis_port : Int32,
  redis_username : String,
  redis_password : String,
  redis_tls_mode : Int32,
  pg_host : String,
  pg_port : Int32,
  database : String,
  user : String,
  password : String,
  tls_mode : Int32,
  key : String,
) -> String {
  @rt.run_noraise(() => {
    let mode = if tls_mode == 1 {
      @socket.TlsMode::StartTls
    } else if tls_mode == 2 {
      @socket.TlsMode::On
    } else {
      @socket.TlsMode::Off
    }
    let redis_mode = if redis_tls_mode == 1 {
      @socket.TlsMode::StartTls
    } else if redis_tls_mode == 2 {
      @socket.TlsMode::On
    } else {
      @socket.TlsMode::Off
    }
    let redis_user = if redis_username == "" { None } else { Some(redis_username) }
    let redis_pass = if redis_password == "" { None } else { Some(redis_password) }
    let redis = @valkey.connect(
      redis_host,
      port=redis_port,
      username=redis_user,
      password=redis_pass,
      tls=redis_mode,
      timeout_ms=3000,
    ) catch {
      @valkey.ValkeyError(msg) => return "CACHE_ERROR: valkey connect: " + msg
    }
    defer redis.close()
    let cached = @valkey.get(redis, key) catch {
      @valkey.ValkeyError(msg) => return "CACHE_ERROR: valkey get: " + msg
    }
    match cached {
      Some(value) => return "hit=true|source=valkey|value=" + value
      None => ()
    }
    let pg = @pg.connect(
      pg_host,
      port=pg_port,
      database=database,
      user=Some(user),
      password=Some(password),
      tls=mode,
      connect_timeout_ms=5000,
      timeout_ms=5000,
    ) catch {
      err => return "CACHE_ERROR: pg connect: " + pg_error_text(err)
    }
    let value = try {
      let result = pg.query(
        "SELECT $1::text AS value",
        params=[@pg.text("pg:" + key)],
      )
      let v = if result.rows.length() > 0 {
        match result.rows[0][0].as_text() {
          Some(s) => s
          None => "<null>"
        }
      } else {
        "<empty>"
      }
      pg.close()
      v
    } catch {
      err => {
        pg.close()
        return "CACHE_ERROR: pg query: " + pg_error_text(err)
      }
    }
    let _ = @valkey.set(redis, key, value, ex=Some(300L)) catch {
      @valkey.ValkeyError(msg) => return "CACHE_ERROR: valkey set: " + msg
    }
    "hit=false|source=pg|value=" + value + "|cached=true"
  })
}

///|
fn pg_error_text(err : @pg.PgClientError) -> String {
  match err {
    @pg.PgServerError(server) => server.message + " (" + server.code + ")"
    @pg.PgAuthError(msg) | @pg.PgTransportError(msg) | @pg.PgProtocolFailure(msg) => msg
  }
}
