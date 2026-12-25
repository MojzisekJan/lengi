# A pointer one past the end is made, compared and subtracted, but never read.
import std/syncio

proc sum(first, last: ptr int): int =
  result = 0
  var p = cast[int](first)
  let stop = cast[int](last)
  while p != stop:
    result = result + cast[ptr int](p)[]
    p = p + sizeof(int)

proc main =
  var a = [1, 2, 3, 4]
  let base = cast[ptr UncheckedArray[int]](addr a[0])
  echo sum(addr base[0], addr base[4])
  echo sum(addr base[4], addr base[4])
  let heap = cast[ptr UncheckedArray[int]](alloc(2 * sizeof(int)))
  heap[0] = 40
  heap[1] = 2
  let past = addr heap[2]
  echo sum(addr heap[0], past)
  echo (cast[int](past) - cast[int](heap)) div sizeof(int)
  dealloc(heap)

main()
