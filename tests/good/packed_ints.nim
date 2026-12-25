# Signed integers of every size at odd addresses, and parts of a larger number.
import std/syncio
type Odd {.packed.} = object
  tag: uint8
  a: int64
  b: int32
  c: int16
  d: int8

proc show(x: Odd) =
  echo x.tag, " ", x.a, " ", x.b, " ", x.c, " ", x.d

proc main =
  var x = Odd(tag: 1, a: -2, b: -3, c: -4, d: -5)
  show x
  x.a = low(int64) + 200
  x.b = 1'i32 shl 30
  x.c = 300
  show x
  var n = -1234567890123
  let p = cast[ptr UncheckedArray[int8]](addr n)
  let q = cast[ptr UncheckedArray[uint16]](addr n)
  for i in 0 ..< 8: echo p[i]
  for i in 0 ..< 4: echo q[i]
main()
