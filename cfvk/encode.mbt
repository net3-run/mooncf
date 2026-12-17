///|
fn write_crlf(buf : @buffer.Buffer) -> Unit {
  buf.write_bytesview(b"\r\n")
}

///|
fn write_array_header(buf : @buffer.Buffer, len : Int32) -> Unit {
  buf.write_byte(b'*')
  buf.write_string_utf8(len.to_string())
  write_crlf(buf)
}

///|
fn write_bulk_bytes(buf : @buffer.Buffer, data : BytesView) -> Unit {
  buf.write_byte(b'$')
  buf.write_string_utf8(data.length().to_string())
  write_crlf(buf)
  buf.write_bytesview(data)
  write_crlf(buf)
}

///|
fn write_bulk_ascii(buf : @buffer.Buffer, text : String) -> Unit {
  buf.write_byte(b'$')
  buf.write_string_utf8(text.length().to_string())
  write_crlf(buf)
  buf.write_string_utf8(text)
  write_crlf(buf)
}

///|
fn write_arg(buf : @buffer.Buffer, arg : Arg) -> Unit {
  match arg {
    Text(s) => write_bulk_bytes(buf, @utf8.encode(s))
    Bin(b) => write_bulk_bytes(buf, b)
    Int(i) => write_bulk_ascii(buf, i.to_string())
    Float(f) => write_bulk_ascii(buf, f.to_string())
    Bool(b) =>
      buf.write_bytesview(if b { b"$1\r\n1\r\n" } else { b"$1\r\n0\r\n" })
  }
}

///|
fn encode_args_to(buf : @buffer.Buffer, args : Array[Arg]) -> Unit {
  write_array_header(buf, args.length())
  for arg in args {
    write_arg(buf, arg)
  }
}

///|
fn encode_text_args_to(buf : @buffer.Buffer, args : Array[String]) -> Unit {
  write_array_header(buf, args.length())
  for arg in args {
    write_bulk_bytes(buf, @utf8.encode(arg))
  }
}

///|
/// Encode a single command into RESP3 array-of-bulk-strings bytes.
pub fn encode_command(args : Array[Arg]) -> Bytes {
  let buf = @buffer.Buffer(capacity=16 + args.length() * 12)
  encode_args_to(buf, args)
  buf.to_bytes()
}

///|
/// Convenience wrapper for all-text commands.
pub fn encode_text_command(args : Array[String]) -> Bytes {
  let buf = @buffer.Buffer(capacity=16 + args.length() * 12)
  encode_text_args_to(buf, args)
  buf.to_bytes()
}

///|
/// Encode a pipeline (multiple commands) into one buffer.
pub fn encode_pipeline(commands : Array[Array[Arg]]) -> Bytes {
  let buf = @buffer.Buffer(capacity=commands.length() * 32)
  for args in commands {
    encode_args_to(buf, args)
  }
  buf.to_bytes()
}
