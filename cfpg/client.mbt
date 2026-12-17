///|
/// PostgreSQL Wire Protocol v3 client built on @socket.CfTransport.

///|
pub suberror PgClientError {
  PgTransportError(String)
  PgProtocolFailure(String)
  PgAuthError(String)
  PgServerError(PgError)
}

///|
pub fn PgClientError::message(self : PgClientError) -> String {
  match self {
    PgTransportError(msg) | PgProtocolFailure(msg) | PgAuthError(msg) => msg
    PgServerError(err) => err.message
  }
}

///|
pub struct PgClient {
  priv transport : @socket.CfTransport
  priv decoder : FrameDecoder
  priv frames : Array[Frame]
  priv mut closed : Bool
  priv server_params : Map[String, String]
  priv notices : Array[PgError]
  priv notifications : Array[(Int32, String, String)]
  priv type_map : Map[Int32, (Bytes) -> PgValue]
  priv mut tx_status : Byte
}

///|
pub fn PgClient::is_closed(self : PgClient) -> Bool {
  self.closed || self.transport.is_closed()
}

///|
pub fn PgClient::transaction_status(self : PgClient) -> Byte {
  self.tx_status
}

///|
pub fn PgClient::in_transaction(self : PgClient) -> Bool {
  self.tx_status == b'T'
}

///|
pub fn PgClient::server_parameter(self : PgClient, name : String) -> String? {
  self.server_params.get(name)
}

///|
pub fn PgClient::take_notices(self : PgClient) -> Array[PgError] {
  let out = self.notices.copy()
  self.notices.clear()
  out
}

///|
pub fn PgClient::take_notifications(self : PgClient) -> Array[(Int32, String, String)] {
  let out = self.notifications.copy()
  self.notifications.clear()
  out
}

///|
pub fn PgClient::set_type_decoder(
  self : PgClient,
  oid : Int32,
  decoder : (Bytes) -> PgValue,
) -> Unit {
  self.type_map.set(oid, decoder)
}

///|
fn write_bytes(client : PgClient, data : Bytes) -> Unit raise PgClientError {
  let written = try {
    client.transport.write(data)
  } catch {
    @socket.SocketError(msg) => raise PgTransportError(msg)
  }
  if written != data.length() {
    raise PgTransportError("short write to PostgreSQL")
  }
}

///|
fn next_frame(client : PgClient) -> Frame raise PgClientError {
  while client.frames.is_empty() {
    let chunk = try {
      client.transport.read()
    } catch {
      @socket.SocketError(msg) => raise PgTransportError(msg)
    }
    match chunk {
      Some(data) => {
        let frames = try {
          client.decoder.feed(data)
        } catch {
          PgProtocolError(msg) => raise PgProtocolFailure(msg)
        }
        for frame in frames {
          client.frames.push(frame)
        }
      }
      None => raise PgTransportError("PostgreSQL connection closed by peer")
    }
  }
  client.frames.remove(0)
}

///|
fn protocol_error(msg : String) -> PgClientError {
  PgProtocolFailure(msg)
}

///|
fn parse_error_frame(payload : Bytes) -> PgError raise PgClientError {
  try {
    parse_error(payload)
  } catch {
    PgProtocolError(msg) => raise PgProtocolFailure(msg)
  }
}

///|
pub fn affected_rows_from_tag(tag : String) -> Int64 {
  let parts = tag.split(" ")
  let mut last = ""
  for part in parts {
    last = part.to_owned()
  }
  try {
    @string.parse_int64(last)
  } catch {
    _ => 0L
  }
}

///|
fn handle_handshake_frame(
  client : PgClient,
  frame : Frame,
  user : String,
  password : String?,
  auth : AuthState,
) -> Bool raise PgClientError {
  match frame.tag {
    b'R' => {
      let message = try {
        parse_auth(frame.payload)
      } catch {
        PgProtocolError(msg) => raise PgProtocolFailure(msg)
      }
      match message {
        AuthOk => auth.authenticated = true
        CleartextPassword => {
          match password {
            Some(pass) => write_bytes(client, password_message(pass))
            None => raise PgAuthError("PostgreSQL password required for cleartext auth")
          }
        }
        Md5Password(salt) => {
          match password {
            Some(pass) => write_bytes(client, md5_password_message(pass, user, salt))
            None => raise PgAuthError("PostgreSQL password required for MD5 auth")
          }
        }
        Sasl(mechanisms) => {
          let mut supported = false
          for mechanism in mechanisms {
            if mechanism == "SCRAM-SHA-256" {
              supported = true
            }
          }
          if !supported {
            raise PgAuthError("PostgreSQL server does not offer SCRAM-SHA-256")
          }
          match password {
            Some(pass) => {
              let (scram, first) = ScramClient::start(pass)
              auth.scram = Some(scram)
              write_bytes(client, first)
            }
            None => raise PgAuthError("PostgreSQL password required for SCRAM-SHA-256")
          }
        }
        SaslContinue(server_first) => {
          match auth.scram {
            Some(scram) => {
              let reply = try {
                scram.reply(server_first)
              } catch {
                PgProtocolError(msg) => raise PgAuthError(msg)
              }
              write_bytes(client, reply)
            }
            None => raise PgAuthError("unexpected SASLContinue without SCRAM state")
          }
        }
        SaslFinal(server_final) => {
          match auth.scram {
            Some(scram) => {
              let ok = try {
                scram.verify(server_final)
              } catch {
                PgProtocolError(msg) => raise PgAuthError(msg)
              }
              if !ok {
                raise PgAuthError("invalid PostgreSQL SCRAM server signature")
              }
            }
            None => raise PgAuthError("unexpected SASLFinal without SCRAM state")
          }
        }
        OtherAuth(code) => raise PgAuthError("unsupported PostgreSQL authentication mode " + code.to_string())
      }
      false
    }
    b'E' => raise PgServerError(parse_error_frame(frame.payload))
    b'S' => {
      let (name, value) = try {
        parse_parameter_status(frame.payload)
      } catch {
        PgProtocolError(msg) => raise PgProtocolFailure(msg)
      }
      client.server_params.set(name, value)
      false
    }
    b'K' => false
    b'N' => {
      client.notices.push(parse_error_frame(frame.payload))
      false
    }
    b'Z' => {
      if frame.payload.length() != 1 {
        raise PgProtocolFailure("invalid ReadyForQuery")
      }
      client.tx_status = frame.payload[0]
      if !auth.authenticated {
        raise PgProtocolFailure("PostgreSQL became ready without authentication")
      }
      true
    }
    _ => raise PgProtocolFailure("unexpected PostgreSQL handshake frame: " + frame.tag.to_int().to_string())
  }
}

///|
priv struct AuthState {
  mut authenticated : Bool
  mut scram : ScramClient?
}

///|
pub async fn connect(
  host : String,
  port~ : Int32 = 5432,
  database~ : String,
  user~ : String? = None,
  password~ : String? = None,
  tls~ : @socket.TlsMode = @socket.TlsMode::Off,
  connect_timeout_ms~ : Int32 = 5000,
  timeout_ms~ : Int32 = 0,
  application_name~ : String? = None,
) -> PgClient raise PgClientError {
  let socket_mode = match tls {
    @socket.TlsMode::Off => @socket.TlsMode::Off
    @socket.TlsMode::On => @socket.TlsMode::On
    @socket.TlsMode::StartTls => @socket.TlsMode::StartTls
  }
  let transport = try {
    @socket.connect(host, port, mode=socket_mode, timeout_ms=connect_timeout_ms)
  } catch {
    @socket.SocketError(msg) => raise PgTransportError(msg)
  }
  let client : PgClient = {
    transport,
    decoder: FrameDecoder(),
    frames: [],
    closed: false,
    server_params: Map([]),
    notices: [],
    notifications: [],
    type_map: Map([]),
    tx_status: b'I',
  }
  let user_name = match user {
    Some(u) => u
    None => database
  }
  if socket_mode is @socket.TlsMode::StartTls {
    write_bytes(client, ssl_request())
    // The server responds with a single byte 'S' (accept) or 'N' (refuse).
    let mut response = b""
    while response.length() == 0 {
      let chunk = try {
        client.transport.read()
      } catch {
        @socket.SocketError(msg) => raise PgTransportError(msg)
      }
      match chunk {
        Some(data) => response = data
        None => raise PgTransportError("PostgreSQL closed during TLS negotiation")
      }
    }
    if response[0] != b'S' {
      client.close()
      raise PgTransportError("PostgreSQL TLS upgrade refused")
    }
    // If the server sent extra bytes together with 'S', keep them for the frame decoder.
    if response.length() > 1 {
      let leftover = Bytes::from_array(response[1:response.length()].to_array())
      let extra = try {
        client.decoder.feed(leftover)
      } catch {
        PgProtocolError(msg) => raise PgProtocolFailure(msg)
      }
      for frame in extra {
        client.frames.push(frame)
      }
    }
    let upgrade_error = try {
      client.transport.start_tls()
      None
    } catch {
      @socket.SocketError(msg) => Some(msg)
    }
    match upgrade_error {
      Some(msg) => {
        client.close()
        raise PgTransportError(msg)
      }
      None => ()
    }
  }
  let extra_params : Array[(String, String)] = []
  match application_name {
    Some(name) => extra_params.push(("application_name", name))
    None => ()
  }
  write_bytes(client, startup(database, user_name, extra=extra_params))
  let auth : AuthState = { authenticated: false, scram: None }
  while true {
    let frame = next_frame(client)
    if handle_handshake_frame(client, frame, user_name, password, auth) {
      break
    }
  }
  if timeout_ms > 0 {
    transport.set_timeout(timeout_ms)
  } else {
    transport.set_timeout(0)
  }
  client
}

///|
pub async fn PgClient::query(
  self : PgClient,
  sql : String,
  params~ : Array[PgParam] = [],
) -> ResultSet raise PgClientError {
  if self.closed || self.transport.is_closed() {
    raise PgTransportError("PostgreSQL connection closed")
  }
  let encoded = if params.length() == 0 {
    simple_query(sql)
  } else {
    encode_extended(sql, params)
  }
  write_bytes(self, encoded)
  let columns : Array[Column] = []
  let rows : Array[Array[PgValue]] = []
  let mut command_tag = ""
  let mut server_error : PgError? = None
  while true {
    let frame = next_frame(self)
    match frame.tag {
      b'T' => {
        let parsed = try {
          parse_row_description(frame.payload)
        } catch {
          PgProtocolError(msg) => raise PgProtocolFailure(msg)
        }
        columns.clear()
        for column in parsed {
          columns.push(column)
        }
      }
      b'D' => {
        let row = try {
          parse_data_row(frame.payload, columns, type_map=Some(self.type_map))
        } catch {
          PgProtocolError(msg) => raise PgProtocolFailure(msg)
        }
        rows.push(row)
      }
      b'C' => {
        command_tag = parse_command_complete(frame.payload)
      }
      b'E' => {
        server_error = Some(parse_error_frame(frame.payload))
      }
      b'N' => {
        self.notices.push(parse_error_frame(frame.payload))
      }
      b'A' => {
        let notification = try {
          parse_notification(frame.payload)
        } catch {
          PgProtocolError(msg) => raise PgProtocolFailure(msg)
        }
        self.notifications.push(notification)
      }
      b'S' => {
        let (name, value) = try {
          parse_parameter_status(frame.payload)
        } catch {
          PgProtocolError(msg) => raise PgProtocolFailure(msg)
        }
        self.server_params.set(name, value)
      }
      b'Z' => {
        if frame.payload.length() != 1 {
          raise PgProtocolFailure("invalid ReadyForQuery")
        }
        self.tx_status = frame.payload[0]
        break
      }
      b'1' | b'2' | b'3' | b'n' | b's' | b'I' | b't' => ()
      _ => raise PgProtocolFailure("unexpected PostgreSQL frame: " + frame.tag.to_int().to_string())
    }
  }
  match server_error {
    Some(err) => raise PgServerError(err)
    None => ()
  }
  { columns, rows, command_tag }
}

///|
pub async fn PgClient::exec(
  self : PgClient,
  sql : String,
  params~ : Array[PgParam] = [],
) -> Int64 raise PgClientError {
  let result = self.query(sql, params~)
  affected_rows_from_tag(result.command_tag)
}

///|
pub async fn PgClient::query_one(
  self : PgClient,
  sql : String,
  params~ : Array[PgParam] = [],
) -> Array[PgValue]? raise PgClientError {
  let result = self.query(sql, params~)
  if result.rows.length() == 0 {
    None
  } else {
    Some(result.rows[0])
  }
}

///|
pub async fn PgClient::query_scalar(
  self : PgClient,
  sql : String,
  params~ : Array[PgParam] = [],
) -> PgValue? raise PgClientError {
  match self.query_one(sql, params~) {
    Some(row) => if row.length() > 0 { Some(row[0]) } else { None }
    None => None
  }
}

///|
pub async fn PgClient::begin(self : PgClient) -> Unit raise PgClientError {
  let _ = self.exec("BEGIN")
  ()
}

///|
pub async fn PgClient::commit(self : PgClient) -> Unit raise PgClientError {
  let _ = self.exec("COMMIT")
  ()
}

///|
pub async fn PgClient::rollback(self : PgClient) -> Unit raise PgClientError {
  let _ = self.exec("ROLLBACK")
  ()
}

///|
pub fn PgClient::close(self : PgClient) -> Unit {
  if !self.closed {
    let _ = try {
      Some(self.transport.write(close_complete()))
    } catch {
      _ => None
    }
    self.transport.close()
    self.closed = true
  }
}

///|
pub fn ResultSet::column_index(self : ResultSet, name : String) -> Int32? {
  let mut i = 0
  while i < self.columns.length() {
    if self.columns[i].name == name {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
pub fn ResultSet::get(self : ResultSet, row_index : Int32, name : String) -> PgValue? {
  if row_index < 0 || row_index >= self.rows.length() {
    return None
  }
  match self.column_index(name) {
    Some(index) =>
      if index < self.rows[row_index].length() {
        Some(self.rows[row_index][index])
      } else {
        None
      }
    None => None
  }
}

///|
pub fn ResultSet::row_count(self : ResultSet) -> Int32 {
  self.rows.length()
}

///|
pub fn ResultSet::column_names(self : ResultSet) -> Array[String] {
  let out : Array[String] = []
  for column in self.columns {
    out.push(column.name)
  }
  out
}
