///|
fn write_decimal(buf : @buffer.Buffer, value : Int64) -> Unit {
  if value == 0 {
    buf.write_byte(b'0')
    return
  }
  if value < 0 {
    buf.write_byte(b'-')
  }
  let mut n = if value < 0 { -value } else { value }
  let digits : Array[Byte] = []
  while n > 0 {
    digits.push((48 + (n % 10).to_int()).to_byte())
    n = n / 10
  }
  for i = digits.length() - 1; i >= 0; i = i - 1 {
    buf.write_byte(digits[i])
  }
}

///|
fn write_lf(buf : @buffer.Buffer) -> Unit {
  buf.write_byte(b'\r')
  buf.write_byte(b'\n')
}

///|
fn write_bulk(buf : @buffer.Buffer, data : BytesView) -> Unit {
  buf.write_byte(b'$')
  write_decimal(buf, data.length().to_int64())
  write_lf(buf)
  buf.write_bytesview(data)
  write_lf(buf)
}

///|
fn arg_bytes(arg : Arg) -> Bytes {
  match arg {
    Text(s) => @utf8.encode(s)
    Bin(b) => b
    Int(i) => @utf8.encode(i.to_string())
    Bool(b) => @utf8.encode(if b { "1" } else { "0" })
    Float(f) => @utf8.encode(f.to_string())
  }
}

///|
fn encode_args_to(buf : @buffer.Buffer, args : Array[Arg]) -> Unit {
  buf.write_byte(b'*')
  write_decimal(buf, args.length().to_int64())
  write_lf(buf)
  for arg in args {
    write_bulk(buf, arg_bytes(arg))
  }
}

///|
/// Encode a single command into RESP3 array-of-bulk-strings bytes.
pub fn encode_command(args : Array[Arg]) -> Bytes {
  let buf = @buffer.Buffer()
  encode_args_to(buf, args)
  buf.to_bytes()
}

///|
/// Convenience wrapper for all-text commands.
pub fn encode_text_command(args : Array[String]) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_byte(b'*')
  write_decimal(buf, args.length().to_int64())
  write_lf(buf)
  for arg in args {
    let data = @utf8.encode(arg)
    write_bulk(buf, data)
  }
  buf.to_bytes()
}

///|
/// Encode a pipeline (multiple commands) into one buffer.
pub fn encode_pipeline(commands : Array[Array[Arg]]) -> Bytes {
  let buf = @buffer.Buffer()
  for args in commands {
    encode_args_to(buf, args)
  }
  buf.to_bytes()
}
