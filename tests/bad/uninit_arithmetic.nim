# expect: uninit-use 10
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[int]](alloc(4 * sizeof(int)))
  for i in 0..2:
    p[i] = i
  var sum = 0
  for i in 0..3:
    sum = sum + p[i]
  echo sum
  dealloc(p)

main()
