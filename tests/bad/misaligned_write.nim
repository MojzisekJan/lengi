# expect: misaligned 7
import std/syncio

proc main =
  let p = cast[int](alloc0(32))
  let f = cast[ptr float](p + 4)
  f[] = 1.5
  echo "written"
  dealloc(cast[pointer](p))

main()
