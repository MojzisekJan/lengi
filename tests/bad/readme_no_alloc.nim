# expect: no-alloc 5
import std/syncio
template noAlloc() {.pragma.}

proc record(log: var seq[int]; value: int) = log.add value

proc mix(log: var seq[int]; a, b: int): int {.noAlloc, noinline.} =
  result = a + b
  record log, result

var log = newSeqOfCap[int](1)
echo mix(log, 1, 2)
echo mix(log, 3, 4)
