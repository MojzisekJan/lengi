# expect: out-of-bounds 16
# lengi: --array-bounds
import std/syncio
type
  Item = object
    a: array[2, int32]
    b: int32
  T = object
    items: array[3, Item]
    last: int32

proc main =
  var t = default(T)
  t.items[1].b = 5
  let p = cast[ptr UncheckedArray[int32]](addr t.items[1].a[0])
  echo p[2]
main()
