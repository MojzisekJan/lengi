# expect: null-access 27
# Both threads may miss the store of the other one, although every load is an acquire and every store a release.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var x, y, seenX, seenY: int
var seen: nil ptr int

proc storeX(arg: pointer) {.nimcall.} =
  atomicStore x, 1, moRelease
  seenY = atomicLoad(y, moAcquire)

proc storeY(arg: pointer) {.nimcall.} =
  atomicStore y, 1, moRelease
  seenX = atomicLoad(x, moAcquire)

proc main {.raises.} =
  for _ in 1..200:
    x = 0
    y = 0
    var a, b: RawThread
    create a, storeX, nil
    create b, storeY, nil
    join a
    join b
    if seenX + seenY > 0: seen = addr x
    echo cast[ptr int](seen)[]
    seen = nil

try: main()
except: echo "no thread"
