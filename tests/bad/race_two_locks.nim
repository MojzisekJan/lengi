# expect: data-race 14
# Both threads hold a lock, but not the same one.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  guards: array[2, Lock]
  total = 0
  workers: array[2, RawThread]

proc work(arg: pointer) {.nimcall.} =
  let i = cast[int](arg)
  acquire guards[i]
  total = total + 1
  release guards[i]

proc main {.raises.} =
  for i in 0..1: initLock guards[i]
  for i in 0..1: create workers[i], work, cast[pointer](i)
  for i in 0..1: join workers[i]
  echo total

try: main()
except: discard
