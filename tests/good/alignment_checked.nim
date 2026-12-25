# A program may look for an aligned place in a byte array.
import std/syncio
proc sum(): int =
  var buf {.noinit.}: array[40, uint8]
  for i in 0 ..< 40: buf[i] = 1'u8
  let start = cast[uint](addr buf[0])
  let first = (start + 7'u) and not 7'u
  result = 0
  for i in 0 ..< 4: result = result + (cast[ptr int](first + uint(i * 8))[] and 0xff)
echo sum()
