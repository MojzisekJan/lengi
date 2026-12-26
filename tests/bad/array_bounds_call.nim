# expect: out-of-bounds 9
# lengi: --array-bounds
import std/syncio
type T = object
  a: array[4, int]
  b: int

proc last(p: ptr UncheckedArray[int]; n: int): int =
  p[n]

proc main =
  var t = T(a: [1, 2, 3, 4], b: 99)
  echo last(cast[ptr UncheckedArray[int]](addr t.a), 4)
main()
