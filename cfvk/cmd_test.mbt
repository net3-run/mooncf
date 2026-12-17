///|
test "scan args with options" {
  let args = @cfvk.scan_args(
    "0",
    pattern=Some("user:*"),
    count=Some(100L),
    type_=Some("hash"),
  )
  assert_eq(
    @cfvk.encode_command(args),
    b"*8\r\n$4\r\nSCAN\r\n$1\r\n0\r\n$5\r\nMATCH\r\n$6\r\nuser:*\r\n$5\r\nCOUNT\r\n$3\r\n100\r\n$4\r\nTYPE\r\n$4\r\nhash\r\n",
  )
}

///|
test "scan args without options" {
  let args = @cfvk.scan_args("17")
  assert_eq(@cfvk.encode_command(args), b"*2\r\n$4\r\nSCAN\r\n$2\r\n17\r\n")
}
