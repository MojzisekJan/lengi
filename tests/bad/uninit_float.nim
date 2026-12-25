# expect: uninit-use 7
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[float]](alloc(2 * sizeof(float)))
  p[0] = 1.0
  let scaled = p[1] * 0.0
  echo scaled == 0.0
  dealloc(p)

main()
