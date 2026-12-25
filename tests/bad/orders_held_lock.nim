# expect: held-lock 12
# lengi: --all-orders
{.feature: "assumeSync".}
# The second thread releases the lock of the first one, but only if it runs after the store of the main thread.
import std / [rawthreads, atomics, locks]

var
  guard: Lock
  ready = 0

proc take(arg: pointer) {.nimcall.} =
  acquire guard

proc give(arg: pointer) {.nimcall.} =
  if atomicLoad(ready) == 1: release guard

proc main() {.raises.} =
  var a, b: RawThread
  initLock guard
  create a, take, nil
  join a
  create b, give, nil
  atomicStore ready, 1
  join b

try: main()
except: discard
