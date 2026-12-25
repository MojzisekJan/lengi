# expect: leak 6
# The registers of a finished call are free at `quit`, so what they still hold is not in use.
import std/syncio

proc lose(n: int) {.noinline.} =
  let p = cast[ptr int](alloc(8))
  p[] = n

proc main =
  for i in 0 ..< 3: lose i
  echo "done"
  quit 0

main()
