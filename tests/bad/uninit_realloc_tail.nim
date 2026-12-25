# expect: uninit-use 9
import std/syncio

proc main =
  var p = cast[ptr UncheckedArray[int32]](alloc0(2 * sizeof(int32)))
  p = cast[ptr UncheckedArray[int32]](realloc(p, 4 * sizeof(int32)))
  var zeros = 0
  for i in 0..3:
    if p[i] == 0'i32:
      inc zeros
  echo zeros
  dealloc(p)

main()
