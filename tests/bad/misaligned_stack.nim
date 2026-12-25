# expect: misaligned 5
import std/syncio

proc readAt(p: ptr UncheckedArray[uint8]; offset: int): int32 =
  result = cast[ptr int32](addr p[offset])[]

proc main =
  var bytes: array[8, uint8] = [1'u8, 0'u8, 0'u8, 0'u8, 2'u8, 0'u8, 0'u8, 0'u8]
  let p = cast[ptr UncheckedArray[uint8]](addr bytes[0])
  echo readAt(p, 4) + readAt(p, 2)

main()
