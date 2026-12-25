# lengi: --all-orders
{.feature: "assumeSync".}
import std / [rawthreads, locks, syncio]
var guard: Lock
var filled: Cond
var items = 0
var t: RawThread
proc consume(arg: pointer) {.nimcall.} =
  acquire guard
  while items == 0: wait filled, guard
  dec items
  release guard
proc main() {.raises.} =
  initLock guard
  initCond filled
  create t, consume, nil
  acquire guard
  inc items
  signal filled
  release guard
  join t
  echo items
try: main()
except: quit 9
