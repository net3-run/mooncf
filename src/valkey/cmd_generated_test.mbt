///|
test "generated args match RESP encoding" {
  assert_eq(@valkey.encode_command(@valkey.args_get("k")), b"*2\r\n$3\r\nGET\r\n$1\r\nk\r\n")
  assert_eq(
    @valkey.encode_command(@valkey.args_lrange("l", 0L, -1L)),
    b"*4\r\n$6\r\nLRANGE\r\n$1\r\nl\r\n$1\r\n0\r\n$2\r\n-1\r\n",
  )
  assert_eq(
    @valkey.encode_command(@valkey.args_mset([("a", "1"), ("b", "2")])),
    b"*5\r\n$4\r\nMSET\r\n$1\r\na\r\n$1\r\n1\r\n$1\r\nb\r\n$1\r\n2\r\n",
  )
}

///|
test "generated command tokens are present" {
  assert_eq(@valkey.CMD_GET, "GET")
  assert_eq(@valkey.CMD_HGETALL, "HGETALL")
  assert_eq(@valkey.CMD_HELLO, "HELLO")
  assert_true(@valkey.command_names.length() >= 50)
}
