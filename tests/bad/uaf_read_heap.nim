# expect: use-after-free 9
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[int]](alloc(4 * sizeof(int)))
  p[0] = 11
  p[1] = 22
  dealloc(p)
  echo p[1]

main()
