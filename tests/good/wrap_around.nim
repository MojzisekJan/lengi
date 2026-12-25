# Signed and unsigned arithmetic wraps, the largest allowed shifts.
import std/syncio

proc main =
  var i8 = 127'i8
  i8 = i8 + 1'i8
  var big = high(int)
  big = big + 1
  var u = 0'u32
  u = u - 1'u32
  echo i8, " ", big == low(int), " ", u, " ", -low(int) == low(int)
  var n = 63
  echo 1'u64 shl n, " ", (-1) shr n, " ", 0xFF'u8 shr (n - 56), " ", 1'u32 shl (n - 32)
  echo -7 div 2, " ", -7 mod 2, " ", 7 div -2, " ", 7 mod -2
  echo uint8(300 and 255), " ", cast[int8](200'u8), " ", cast[uint32](-1'i32)

main()
