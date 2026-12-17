///|
test "hello_args without auth" {
  let out = @valkey.encode_command(@valkey.hello_args())
  assert_eq(out, b"*2\r\n$5\r\nHELLO\r\n$1\r\n3\r\n")
}

///|
test "hello_args with auth and client name" {
  let out = @valkey.encode_command(
    @valkey.hello_args(username=Some("u"), password=Some("p"), client_name=Some("n")),
  )
  assert_eq(
    out,
    b"*7\r\n$5\r\nHELLO\r\n$1\r\n3\r\n$4\r\nAUTH\r\n$1\r\nu\r\n$1\r\np\r\n$7\r\nSETNAME\r\n$1\r\nn\r\n",
  )
}

///|
test "hello_args password only uses default user" {
  let out = @valkey.encode_command(@valkey.hello_args(password=Some("secret")))
  assert_eq(
    out,
    b"*5\r\n$5\r\nHELLO\r\n$1\r\n3\r\n$4\r\nAUTH\r\n$7\r\ndefault\r\n$6\r\nsecret\r\n",
  )
}
