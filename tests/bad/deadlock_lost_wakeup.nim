# expect: deadlock 28
# lengi: --many-seeds:300
{.feature: "assumeSync".}
# The waiting thread looks at the flag before it takes the lock, so the wake-up can come in between.
import std / [rawthreads, locks, atomics]
var guard: Lock
var cond: Cond
var ready = 0
proc waiter(arg: pointer) {.nimcall.} =
  if atomicLoad(ready) == 0:
    acquire guard
    wait cond, guard
    release guard
proc work(n: int): int =
  result = 0
  for i in 0 ..< n: result = (result * 31 + i) and 1023
proc main() {.raises.} =
  initLock guard
  initCond cond
  var t: RawThread
  create t, waiter, nil
  var x = 0
  for i in 0 ..< 20: x += work(100)
  acquire guard
  atomicStore ready, 1
  signal cond
  release guard
  join t
try: main()
except: discard
