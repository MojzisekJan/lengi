# expect: lost-update 16
# lengi: --lost-updates
# With numbers that have a fraction.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  gate: Lock
  real = 0.0

proc floats() =
  acquire gate
  let old = real
  release gate
  acquire gate
  real = old * 1.5 + 1.0
  release gate

proc work(arg: pointer) {.nimcall.} =
  for k in 1..30: floats()

proc main() {.raises.} =
  initLock gate
  var a, b: RawThread
  create a, work, nil
  create b, work, nil
  join a
  join b

try: main()
except: echo "no thread"
