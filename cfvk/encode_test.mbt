///|
test "encode get command" {
  let out = @cfvk.encode_text_command(["GET", "key"])
  assert_eq(out, b"*2\r\n$3\r\nGET\r\n$3\r\nkey\r\n")
}

///|
test "encode utf8 argument uses byte length" {
  let out = @cfvk.encode_command([
    @cfvk.text("SET"),
    @cfvk.text("名"),
    @cfvk.text("值"),
  ])
  assert_eq(
    out, b"*3\r\n$3\r\nSET\r\n$3\r\n\xe5\x90\x8d\r\n$3\r\n\xe5\x80\xbc\r\n",
  )
}

///|
test "encode binary payload preserves nul and 0xff" {
  let data = Bytes::from_array([b'\x00', b'\xff', b'a'])
  let out = @cfvk.encode_command([@cfvk.bin(data)])
  assert_eq(out, b"*1\r\n$3\r\n\x00\xffa\r\n")
}

///|
test "encode integer bool and empty command" {
  assert_eq(
    @cfvk.encode_command([@cfvk.int(42), @cfvk.boolean(true)]),
    b"*2\r\n$2\r\n42\r\n$1\r\n1\r\n",
  )
  assert_eq(@cfvk.encode_text_command([]), b"*0\r\n")
}

///|
test "encode pipeline concatenates commands" {
  let out = @cfvk.encode_pipeline([
    [@cfvk.text("PING")],
    [@cfvk.text("DEL"), @cfvk.text("a")],
  ])
  assert_eq(out, b"*1\r\n$4\r\nPING\r\n*2\r\n$3\r\nDEL\r\n$1\r\na\r\n")
}

///|
test "encode int64 min value without overflow" {
  let out = @cfvk.encode_command([
    @cfvk.int(-9223372036854775808L),
    @cfvk.boolean(false),
    @cfvk.float(1.5),
  ])
  assert_eq(
    out, b"*3\r\n$20\r\n-9223372036854775808\r\n$1\r\n0\r\n$3\r\n1.5\r\n",
  )
}
