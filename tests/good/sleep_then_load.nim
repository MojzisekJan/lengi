# After a sleep an atomic load gives what another thread has stored meanwhile.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

proc usleep(n: cuint): cint {.importc, header: "<unistd.h>".}

var ready: int

proc work(arg: pointer) {.nimcall.} = atomicStore ready, 1

proc main() {.raises.} =
  var missed = 0
  for _ in 1..50:
    atomicStore ready, 0
    var worker: RawThread
    create worker, work, nil
    discard usleep(20_000)
    if atomicLoad(ready) == 0: inc missed
    join worker
  echo "missed: ", missed

try: main()
except: echo "no thread"
