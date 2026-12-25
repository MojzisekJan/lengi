# expect: null-access 13
# A weak compare-exchange may fail although the value is the expected one, so it belongs into a loop.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var owner: int
var treasure: nil ptr int

proc take(arg: pointer) {.nimcall.} =
  var free = 0
  if atomicCompareExchangeWeak(owner, free, 1, moAcquire): treasure = addr owner
  # nobody else wants it
  echo cast[ptr int](treasure)[]

proc main {.raises.} =
  for _ in 1..200:
    owner = 0
    treasure = nil
    var a: RawThread
    create a, take, nil
    join a

try: main()
except: echo "no thread"
