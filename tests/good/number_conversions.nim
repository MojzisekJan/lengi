# Numbers that need all bits of their type, on the way through floats and smaller types.
import std/syncio

proc show(x: float; y: float32) =
  echo int(x), " ", int32(x / 4.0), " ", uint32(x), " ", uint64(x), " ", int16(x / 1.0e6), " ", int(y), " ", uint32(y)

proc widen(a: ptr UncheckedArray[int8]; b: ptr UncheckedArray[int16]; c: ptr UncheckedArray[int32]) =
  # whole words, then only the lower part of them
  for i in 0 .. 3: echo a[i], " ", b[i], " ", c[i], " ", int(a[i]) * 2, " ", int(b[i]) * 2, " ", int(c[i]) * 2

proc main =
  show 3_000_000_000.0, 3_000_000_000'f32
  show 4_294_967_295.0, 16_777_216'f32
  let big = 18_446_744_073_709_549_568.0
  echo uint64(big), " ", uint64(big / 2.0), " ", uint64(9_223_372_036_854_775_808.0)
  var u = high(uint64)
  var v = 1'u64 shl 63
  echo float(u) == 18446744073709551616.0, " ", float32(v) == 9223372036854775808'f32, " ", float(v) == 9223372036854775808.0
  echo int(-2.75), " ", int(2.75), " ", int32(-0.5), " ", bool(ord(2.5 > 1.0))
  var a = [-1'i8, 127'i8, -128'i8, 5'i8]
  var b = [-1'i16, 32767'i16, -32768'i16, 5'i16]
  var c = [-1'i32, high(int32), low(int32), 5'i32]
  widen cast[ptr UncheckedArray[int8]](addr a[0]), cast[ptr UncheckedArray[int16]](addr b[0]),
        cast[ptr UncheckedArray[int32]](addr c[0])

main()
