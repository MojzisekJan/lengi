# lengi: known lost-update, only with --lost-updates
# A thread computes a new value without the lock. Another one has written meanwhile.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  gate: Lock
  total = 0

proc direct() =
  acquire gate
  let old = total
  release gate
  acquire gate
  total = old + 1
  release gate

proc work(arg: pointer) {.nimcall.} =
  for k in 1..30: direct()

proc main() {.raises.} =
  initLock gate
  var a, b: RawThread
  create a, work, nil
  create b, work, nil
  join a
  join b

try: main()
except: echo "no thread"
