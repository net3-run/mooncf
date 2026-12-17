///|
test "encode get command" {
  let out = @valkey.encode_text_command(["GET", "key"])
  assert_eq(out, b"*2\r\n$3\r\nGET\r\n$3\r\nkey\r\n")
}

///|
test "encode utf8 argument uses byte length" {
  let out = @valkey.encode_command([@valkey.text("SET"), @valkey.text("名"), @valkey.text("值")])
  assert_eq(out, b"*3\r\n$3\r\nSET\r\n$3\r\n\xe5\x90\x8d\r\n$3\r\n\xe5\x80\xbc\r\n")
}

///|
test "encode binary payload preserves nul and 0xff" {
  let data = Bytes::from_array([b'\x00', b'\xff', b'a'])
  let out = @valkey.encode_command([@valkey.bin(data)])
  assert_eq(out, b"*1\r\n$3\r\n\x00\xffa\r\n")
}

///|
test "encode integer bool and empty command" {
  assert_eq(
    @valkey.encode_command([@valkey.int(42), @valkey.boolean(true)]),
    b"*2\r\n$2\r\n42\r\n$1\r\n1\r\n",
  )
  assert_eq(@valkey.encode_text_command([]), b"*0\r\n")
}

///|
test "encode pipeline concatenates commands" {
  let out = @valkey.encode_pipeline([
    [@valkey.text("PING")],
    [@valkey.text("DEL"), @valkey.text("a")],
  ])
  assert_eq(out, b"*1\r\n$4\r\nPING\r\n*2\r\n$3\r\nDEL\r\n$1\r\na\r\n")
}
