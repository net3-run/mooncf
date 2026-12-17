///|
fn pg_value_text(value : @pg.PgValue) -> String {
  match value.as_text() {
    Some(text) => text
    None => "<null>"
  }
}

///|
pub fn query(
  host : String,
  port : Int32,
  database : String,
  user : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @rt.run_noraise(() => {
    let mode = if tls_mode == 1 {
      @socket.TlsMode::StartTls
    } else if tls_mode == 2 {
      @socket.TlsMode::On
    } else {
      @socket.TlsMode::Off
    }
    let client = @pg.connect(
      host,
      port=port,
      database=database,
      user=Some(user),
      password=Some(password),
      tls=mode,
      connect_timeout_ms=5000,
      timeout_ms=5000,
      application_name=Some("mooncf-demo"),
    ) catch {
      @pg.PgServerError(err) => return "PG_SERVER_ERROR: " + err.message + " (" + err.code + ")"
      @pg.PgAuthError(msg) => return "PG_AUTH_ERROR: " + msg
      @pg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: " + msg
    }
    defer client.close()
    let response = try {
      let result = client.query(
        "SELECT $1::text AS greeting, $2::int AS n, $3::bool AS flag, $4::bytea AS data, NULL::text AS empty, $5::float8 AS score",
        params=[
          @pg.text("你好"),
          @pg.int(42L),
          @pg.boolean(true),
          @pg.bytes(b"\x00\xff"),
          @pg.float(3.5),
        ],
      )
      let row_text = if result.rows.length() == 1 {
        let row = result.rows[0]
        let greeting = pg_value_text(row[0])
        let n = match row[1].as_int() {
          Some(v) => v.to_string()
          None => "<nil>"
        }
        let flag = match row[2].as_bool() {
          Some(v) => v.to_string()
          None => "<nil>"
        }
        let data_len = match row[3].as_bytes() {
          Some(bytes) => bytes.length().to_string()
          None => "<nil>"
        }
        let data_hex = match row[3].as_bytes() {
          Some(bytes) => @codec.hex_encode(bytes)
          None => "<nil>"
        }
        let empty = row[4].is_null().to_string()
        let score = match row[5].as_float() {
          Some(v) => v.to_string()
          None => "<nil>"
        }
        greeting + "|n=" + n + "|flag=" + flag + "|data_len=" + data_len + "|data=" + data_hex + "|empty=" + empty + "|score=" + score
      } else {
        "rows=" + result.rows.length().to_string()
      }
      let _ = client.exec("DROP TABLE IF EXISTS mooncf_demo")
      let _ = client.exec("CREATE TEMP TABLE mooncf_demo (id int, name text)")
      client.begin()
      let inserted = client.exec(
        "INSERT INTO mooncf_demo (id, name) VALUES ($1, $2)",
        params=[@pg.int(1L), @pg.text("rolled")],
      )
      client.rollback()
      let after_rollback = match client.query_scalar("SELECT count(*) FROM mooncf_demo") {
        Some(v) => pg_value_text(v)
        None => "<nil>"
      }
      client.begin()
      let _ = client.exec(
        "INSERT INTO mooncf_demo (id, name) VALUES ($1, $2)",
        params=[@pg.int(2L), @pg.text("kept")],
      )
      let _ = client.exec(
        "INSERT INTO mooncf_demo (id, name) VALUES ($1, $2)",
        params=[@pg.int(3L), @pg.text("also kept")],
      )
      client.commit()
      let after_commit = match client.query_scalar("SELECT count(*) FROM mooncf_demo") {
        Some(v) => pg_value_text(v)
        None => "<nil>"
      }
      let error_info = try {
        let _ = client.query("SELECT * FROM no_such_table_mooncf")
        "none"
      } catch {
        @pg.PgServerError(err) => err.code + ":" + err.message
        _ => "other"
      }
      "row=" + row_text +
      "|inserted=" + inserted.to_string() +
      "|after_rollback=" + after_rollback +
      "|after_commit=" + after_commit +
      "|error=" + error_info +
      "|server_version=" + client.server_parameter("server_version").unwrap_or("<nil>")
    } catch {
      @pg.PgServerError(err) => "PG_SERVER_ERROR: " + err.message + " (" + err.code + ")"
      @pg.PgAuthError(msg) => "PG_AUTH_ERROR: " + msg
      @pg.PgTransportError(msg) => "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => "PG_PROTOCOL_ERROR: " + msg
    }
    response
  })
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
  @rt.run_noraise(() => {
    let mode = if tls_mode == 1 {
      @socket.TlsMode::StartTls
    } else if tls_mode == 2 {
      @socket.TlsMode::On
    } else {
      @socket.TlsMode::Off
    }
    let client = @pg.connect(
      host,
      port=port,
      database=database,
      user=Some(user),
      password=Some(password),
      tls=mode,
      connect_timeout_ms=5000,
      timeout_ms=5000,
      application_name=Some("mooncf-demo"),
    ) catch {
      @pg.PgServerError(err) => return "PG_SERVER_ERROR: " + err.message + " (" + err.code + ")"
      @pg.PgAuthError(msg) => return "PG_AUTH_ERROR: " + msg
      @pg.PgTransportError(msg) => return "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => return "PG_PROTOCOL_ERROR: " + msg
    }
    defer client.close()
    try {
      match client.query_scalar("SELECT version()") {
        Some(value) => pg_value_text(value)
        None => "<nil>"
      }
    } catch {
      @pg.PgServerError(err) => "PG_SERVER_ERROR: " + err.message + " (" + err.code + ")"
      @pg.PgAuthError(msg) => "PG_AUTH_ERROR: " + msg
      @pg.PgTransportError(msg) => "PG_TRANSPORT_ERROR: " + msg
      @pg.PgProtocolFailure(msg) => "PG_PROTOCOL_ERROR: " + msg
    }
  })
}
