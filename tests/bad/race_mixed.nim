# expect: data-race 17
# One side is atomic, the other is not.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  hits = 0
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  for i in 1..10: atomicInc hits

proc main {.raises.} =
  create worker, work, nil
  # waits long enough in practice
  for i in 1..2000: cpuRelax()
  echo hits
  join worker

try: main()
except: discard
