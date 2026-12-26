# expect: out-of-bounds 13
# lengi: --array-bounds
import std/syncio
type T = object
  length: int
  a: array[4, int]

proc main =
  var t = T(length: 4, a: [1, 2, 3, 4])
  let p = cast[ptr UncheckedArray[int]](addr t.a[0])
  var i = 3
  while i > 0: dec i
  echo p[i - 1]
main()
