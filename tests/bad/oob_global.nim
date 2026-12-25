# expect: out-of-bounds 7
import std/syncio

var counters: array[8, int32]

proc bump(p: ptr UncheckedArray[int32]; i: int) =
  p[i] = p[i] + 1'i32

bump(cast[ptr UncheckedArray[int32]](addr counters[0]), 7)
bump(cast[ptr UncheckedArray[int32]](addr counters[0]), 8)
echo counters[7]
