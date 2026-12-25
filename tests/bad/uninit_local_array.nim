# expect: uninit-use 12
import std/syncio

proc main =
  var buf {.noinit.}: array[4, int]
  buf[0] = 1
  buf[1] = 2
  buf[3] = 4
  let p = cast[ptr UncheckedArray[int]](addr buf[0])
  var total = 0
  for i in 0..3:
    if p[i] > 1:
      total = total + 1
  echo total

main()
