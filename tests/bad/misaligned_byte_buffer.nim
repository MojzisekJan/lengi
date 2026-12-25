# expect: misaligned 7
# A byte array has no alignment, even where the compiler happens to put it in a good place.
import std/syncio
proc first(n: int): int =
  var buf {.noinit.}: array[32, uint8]
  for i in 0 ..< 32: buf[i] = uint8(i + n)
  result = cast[ptr int](addr buf[0])[]
echo first(1)
