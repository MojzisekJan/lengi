# expect: lost-update 18
# lengi: --lost-updates
# Each proc takes the lock, but the two calls together are not one step.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  gate: Lock
  total = 0

proc getTotal(): int =
  acquire gate
  result = total
  release gate

proc setTotal(x: int) =
  acquire gate
  total = x
  release gate

proc viaProcs() = setTotal(getTotal() + 1)

proc work(arg: pointer) {.nimcall.} =
  for k in 1..30: viaProcs()

proc main() {.raises.} =
  initLock gate
  var a, b: RawThread
  create a, work, nil
  create b, work, nil
  join a
  join b

try: main()
except: echo "no thread"
