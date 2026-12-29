# lengi: --all-orders
# A lock that its owner takes twice.
{.feature: "assumeSync".}
import std / [rawthreads, rlocks, syncio]

var
  guard: RLock
  items = 0
  worker: RawThread

proc add2 =
  acquire guard
  acquire guard
  inc items, 2
  release guard
  release guard

proc work(arg: pointer) {.nimcall.} = add2()

proc main() {.raises.} =
  initRLock guard
  create worker, work, nil
  add2()
  join worker
  echo items

try: main()
except: quit 9
