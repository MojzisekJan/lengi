# expect: held-lock 9
{.feature: "assumeSync".}
import std / [rawthreads, locks, syncio]
var guard: Lock
var worker: RawThread
var total = 0

proc add(arg: pointer) {.nimcall.} =
  acquire guard
  let n = cast[int](arg)
  if n == 0: return
  total = total + n
  release guard

proc main() {.raises.} =
  create worker, add, nil
  join worker
  echo total

try: main()
except: discard
