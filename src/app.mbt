///|
#export_name("pg_version")
pub fn pg_version(
  host : String,
  port : Int32,
  database : String,
  user : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @demo.pg_version(host, port, database, user, password, tls_mode)
}

///|
#export_name("valkey_version")
pub fn valkey_version(
  host : String,
  port : Int32,
  username : String,
  password : String,
  tls_mode : Int32,
) -> String {
  @demo.valkey_version(host, port, username, password, tls_mode)
}
