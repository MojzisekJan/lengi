# expect: out-of-bounds 9
# A distance inside one block, added to another place in it, must not reach the next block.
import std/syncio

proc main =
  let a = cast[int](alloc0(32))
  let b = cast[int](alloc0(32))
  let half = (a + 16) - a
  echo cast[ptr int](a + half + half)[], b
main()
