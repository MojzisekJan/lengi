# expect: use-after-free 8
# allocator: default
import std/syncio
proc main =
  let p = cast[ptr UncheckedArray[int]](alloc(16))
  p[0] = 5
  dealloc p
  echo p[0]
main()
