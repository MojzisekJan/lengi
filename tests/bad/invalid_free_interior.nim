# expect: invalid-free 7
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[int]](alloc0(4 * sizeof(int)))
  echo p[1]
  dealloc(addr p[1])

main()
