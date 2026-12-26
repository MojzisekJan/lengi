# expect: out-of-bounds 14
# lengi: --array-bounds
import std/syncio
{.feature: "assumeSync".}
type T = object
  head: int
  a: array[4, uint8]
  sum: uint32
var t = T(head: 1, a: [1'u8, 2, 3, 4], sum: 0)

proc main =
  let p = cast[ptr UncheckedArray[uint8]](addr t.a[0])
  var sum = 0'u32
  for i in 0 .. 4: sum += uint32(p[i])
  t.sum = sum
  echo t.sum
main()
