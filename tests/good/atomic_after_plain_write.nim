# After a plain write no atomic load gives a value that was stored before it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics, locks]

var
  x = 0
  seen = 0
  gate: Lock
  idle, w, r: RawThread

proc waits(arg: pointer) {.nimcall.} =
  acquire gate
  release gate

proc first(arg: pointer) {.nimcall.} = atomicStore x, 5, moRelaxed
proc second(arg: pointer) {.nimcall.} = atomicStore x, 7, moRelaxed
proc reader(arg: pointer) {.nimcall.} = seen = atomicLoad(x, moRelaxed)

proc main {.raises.} =
  initLock gate
  acquire gate
  create idle, waits, nil
  var wrong = 0
  for i in 1..20:
    create w, first, nil
    join w
    x = 0
    create w, second, nil
    create r, reader, nil
    join w
    join r
    if seen != 0 and seen != 7:
      echo "round ", i, ": the load gave ", seen, ", but x was 0 and then 7"
      inc wrong
  release gate
  join idle
  echo "impossible values: ", wrong

try: main()
except: echo "no thread"
