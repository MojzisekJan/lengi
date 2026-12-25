# expect: use-after-free 10
# The address is computed from two blocks, and the one it is in is gone.
import std/syncio

proc main =
  let a = cast[int](alloc0(8))
  let b = cast[int](alloc0(8))
  let distance = b - a
  dealloc(cast[pointer](b))
  echo cast[ptr int](a + distance)[]
  dealloc(cast[pointer](a))
main()
