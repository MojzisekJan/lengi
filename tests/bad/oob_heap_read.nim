# expect: out-of-bounds 11
import std/syncio

proc main =
  let n = 5
  let p = cast[ptr UncheckedArray[int32]](alloc(n * sizeof(int32)))
  for i in 0..<n:
    p[i] = int32(i)
  var sum = 0'i32
  for i in 0..n:
    sum = sum + p[i]
  echo sum
  dealloc(p)

main()
