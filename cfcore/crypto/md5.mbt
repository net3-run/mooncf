///|
/// Pure MoonBit MD5, used for PostgreSQL MD5 authentication.

///|
fn rotl32(x : UInt32, r : Int32) -> UInt32 {
  x.shl(r).lor(x.lsr(32 - r))
}

///|
let md5_k : Array[UInt32] = [
  0xd76aa478U, 0xe8c7b756U, 0x242070dbU, 0xc1bdceeeU,
  0xf57c0fafU, 0x4787c62aU, 0xa8304613U, 0xfd469501U,
  0x698098d8U, 0x8b44f7afU, 0xffff5bb1U, 0x895cd7beU,
  0x6b901122U, 0xfd987193U, 0xa679438eU, 0x49b40821U,
  0xf61e2562U, 0xc040b340U, 0x265e5a51U, 0xe9b6c7aaU,
  0xd62f105dU, 0x02441453U, 0xd8a1e681U, 0xe7d3fbc8U,
  0x21e1cde6U, 0xc33707d6U, 0xf4d50d87U, 0x455a14edU,
  0xa9e3e905U, 0xfcefa3f8U, 0x676f02d9U, 0x8d2a4c8aU,
  0xfffa3942U, 0x8771f681U, 0x6d9d6122U, 0xfde5380cU,
  0xa4beea44U, 0x4bdecfa9U, 0xf6bb4b60U, 0xbebfbc70U,
  0x289b7ec6U, 0xeaa127faU, 0xd4ef3085U, 0x04881d05U,
  0xd9d4d039U, 0xe6db99e5U, 0x1fa27cf8U, 0xc4ac5665U,
  0xf4292244U, 0x432aff97U, 0xab9423a7U, 0xfc93a039U,
  0x655b59c3U, 0x8f0ccc92U, 0xffeff47dU, 0x85845dd1U,
  0x6fa87e4fU, 0xfe2ce6e0U, 0xa3014314U, 0x4e0811a1U,
  0xf7537e82U, 0xbd3af235U, 0x2ad7d2bbU, 0xeb86d391U,
]

///|
let md5_s : Array[Int32] = [
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
]

///|
pub fn md5(data : BytesView) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_bytesview(data)
  buf.write_byte(b'\x80')
  let bit_len = data.length().to_uint64() * 8UL
  while buf.length() % 64 != 56 {
    buf.write_byte(b'\x00')
  }
  buf.write_uint64_le(bit_len)
  let padded = buf.to_bytes()
  let mut a0 : UInt32 = 0x67452301U
  let mut b0 : UInt32 = 0xefcdab89U
  let mut c0 : UInt32 = 0x98badcfeU
  let mut d0 : UInt32 = 0x10325476U
  let blocks = padded.length() / 64
  for block = 0; block < blocks; block = block + 1 {
    let m : Array[UInt32] = Array::make(16, 0U)
    let base = block * 64
    for j = 0; j < 16; j = j + 1 {
      let off = base + j * 4
      let w = padded[off].to_uint() |
        (padded[off + 1].to_uint() << 8) |
        (padded[off + 2].to_uint() << 16) |
        (padded[off + 3].to_uint() << 24)
      m[j] = w
    }
    let mut a = a0
    let mut b = b0
    let mut c = c0
    let mut d = d0
    for i = 0; i < 64; i = i + 1 {
      let mut f : UInt32 = 0U
      let mut g : Int32 = 0
      if i < 16 {
        f = b.land(c).lor(b.lnot().land(d))
        g = i
      } else if i < 32 {
        f = d.land(b).lor(d.lnot().land(c))
        g = (5 * i + 1) % 16
      } else if i < 48 {
        f = b.lxor(c).lxor(d)
        g = (3 * i + 5) % 16
      } else {
        f = c.lxor(b.lor(d.lnot()))
        g = (7 * i) % 16
      }
      let temp = d
      d = c
      c = b
      let sum = a + f + md5_k[i] + m[g]
      b = b + rotl32(sum, md5_s[i])
      a = temp
    }
    a0 = a0 + a
    b0 = b0 + b
    c0 = c0 + c
    d0 = d0 + d
  }
  let out = @buffer.Buffer()
  out.write_uint_le(a0)
  out.write_uint_le(b0)
  out.write_uint_le(c0)
  out.write_uint_le(d0)
  out.to_bytes()
}

///|
pub fn md5_hex(data : BytesView) -> String {
  @codec.hex_encode(md5(data))
}
