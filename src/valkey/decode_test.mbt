///|
fn render(r : @valkey.Resp) -> String {
  match r {
    @valkey.Simple(s) => "+" + s
    @valkey.Error(s) => "-" + s
    @valkey.Int(i) => ":" + i.to_string()
    @valkey.Big(s) => "(" + s
    @valkey.Double(d) => "," + d.to_string()
    @valkey.Bool(b) => "#" + (if b { "t" } else { "f" })
    @valkey.Null => "_"
    @valkey.Bulk(b) => {
      let s = @utf8.decode_lossy(b)
      "$" + b.length().to_string() + ":" + s
    }
    @valkey.BlobError(b) => "!" + @utf8.decode_lossy(b)
    @valkey.Verbatim(enc, b) => "=" + enc + ":" + @utf8.decode_lossy(b)
    @valkey.Array(items) => render_list("*", items)
    @valkey.Set(items) => render_list("~", items)
    @valkey.Push(items) => render_list(">", items)
    @valkey.Map(pairs) => {
      let parts : Array[String] = []
      for (k, v) in pairs {
        parts.push(render(k) + "=>" + render(v))
      }
      "%[" + parts.join(",") + "]"
    }
  }
}

///|
fn render_list(prefix : String, items : Array[@valkey.Resp]) -> String {
  let parts : Array[String] = []
  for item in items {
    parts.push(render(item))
  }
  prefix + "[" + parts.join(",") + "]"
}

///|
fn decode_one(data : Bytes) -> String raise {
  let values = @valkey.decode_all(data)
  assert_eq(values.length(), 1)
  render(values[0])
}

///|
test "decode RESP3 scalars" {
  assert_eq(decode_one(b"+OK\r\n"), "+OK")
  assert_eq(decode_one(b"-ERR bad\r\n"), "-ERR bad")
  assert_eq(decode_one(b":42\r\n"), ":42")
  assert_eq(decode_one(b":-7\r\n"), ":-7")
  assert_eq(decode_one(b"#t\r\n"), "#t")
  assert_eq(decode_one(b"#f\r\n"), "#f")
  assert_eq(decode_one(b"_\r\n"), "_")
  assert_eq(decode_one(b"(12345678901234567890\r\n"), "(12345678901234567890")
  assert_eq(decode_one(b",1.5\r\n"), ",1.5")
}

///|
test "decode RESP3 bulk binary verbatim blob error" {
  assert_eq(decode_one(b"$5\r\nhello\r\n"), "$5:hello")
  assert_eq(decode_one(b"$-1\r\n"), "_")
  let raw = Bytes::from_array([b'$', b'3', b'\r', b'\n', b'\x00', b'\xff', b'a', b'\r', b'\n'])
  let values = @valkey.decode_all(raw)
  match values[0] {
    @valkey.Bulk(b) => {
      assert_eq(b.length(), 3)
      assert_eq(b[0].to_int(), 0)
      assert_eq(b[1].to_int(), 255)
      assert_eq(b[2], b'a')
    }
    _ => fail("expected bulk")
  }
  assert_eq(decode_one(b"=10\r\ntxt:hello!\r\n"), "=txt:hello!")
  assert_eq(decode_one(b"!4\r\nboom\r\n"), "!boom")
}

///|
test "decode RESP3 aggregates" {
  assert_eq(decode_one(b"*3\r\n:1\r\n+two\r\n$5\r\nthree\r\n"), "*[:1,+two,$5:three]")
  assert_eq(decode_one(b"~2\r\n+a\r\n+b\r\n"), "~[+a,+b]")
  assert_eq(decode_one(b">3\r\n+message\r\n+ch\r\n+hi\r\n"), ">[+message,+ch,+hi]")
  assert_eq(decode_one(b"%2\r\n+key\r\n:1\r\n+other\r\n:2\r\n"), "%[+key=>:1,+other=>:2]")
  assert_eq(decode_one(b"*-1\r\n"), "_")
  assert_eq(decode_one(b"%-1\r\n"), "_")
}

///|
test "decode multiple replies in one chunk" {
  let values = @valkey.decode_all(b"+PONG\r\n:2\r\n$1\r\na\r\n")
  assert_eq(values.length(), 3)
  assert_eq(render(values[0]), "+PONG")
  assert_eq(render(values[1]), ":2")
  assert_eq(render(values[2]), "$1:a")
}

///|
test "decode arbitrary byte-by-byte split" {
  let data = b"*4\r\n$5\r\nhello\r\n%2\r\n+a\r\n:1\r\n+b\r\n:2\r\n$3\r\n\x00\xffx\r\n~1\r\n#t\r\n"
  let decoder = @valkey.Decoder()
  let values : Array[@valkey.Resp] = []
  for i = 0; i < data.length(); i = i + 1 {
    let chunk = Bytes::from_array(data[i:i + 1].to_array())
    for value in decoder.feed(chunk) {
      values.push(value)
    }
  }
  assert_eq(decoder.pending_length(), 0)
  assert_eq(values.length(), 1)
  assert_eq(
    render(values[0]),
    "*[$5:hello,%[+a=>:1,+b=>:2],$3:\u{0}\u{fffd}x,~[#t]]",
  )
}

///|
test "decode error frames" {
  let messages : Array[String] = []
  for bad in [b"@bad\r\n", b"$3\r\nabcXX", b"#x\r\n", b":notint\r\n", b"$5\r\nabc"] {
    try {
      let _ = @valkey.decode_all(bad)
      messages.push("no error")
    } catch {
      @valkey.RespError(msg) => messages.push(msg)
      _ => messages.push("other error")
    }
  }
  assert_true(messages[0].length() > 0)
  assert_true(messages[1].length() > 0)
  assert_true(messages[2].length() > 0)
  assert_true(messages[3].length() > 0)
  // truncated $5 frame simply needs more bytes, no error
  assert_eq(messages[4], "no error")
}
