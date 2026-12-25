# realloc may keep the address or move the block. Only the new pointer is used.
import std/syncio

proc main =
  var p = cast[ptr UncheckedArray[int32]](alloc(100 * sizeof(int32)))
  for i in 0..99:
    p[i] = int32(i)
  p = cast[ptr UncheckedArray[int32]](realloc(p, 99 * sizeof(int32)))
  p = cast[ptr UncheckedArray[int32]](realloc(p, 10 * sizeof(int32)))
  p = cast[ptr UncheckedArray[int32]](realloc(p, 10 * sizeof(int32)))
  p = cast[ptr UncheckedArray[int32]](realloc(p, 3000 * sizeof(int32)))
  p[2999] = 1'i32
  var sum = 0'i32
  for i in 0..9:
    sum = sum + p[i]
  echo sum + p[2999]
  dealloc(p)
  let q = cast[ptr UncheckedArray[int]](realloc(nil, 16))
  q[1] = 3
  echo q[1]
  dealloc(q)

main()
