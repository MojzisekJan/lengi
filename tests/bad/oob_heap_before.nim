# expect: out-of-bounds 10
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[int]](alloc(3 * sizeof(int)))
  p[0] = 1
  p[1] = 2
  p[2] = 2
  var i = 2
  while p[i] == 2:
    dec i
    if i == 0: p[0] = 2
  echo i
  dealloc(p)

main()
