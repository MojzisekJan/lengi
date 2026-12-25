# expect: data-race 13
# The flag is atomic, but a relaxed store does not carry the message with it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  message = 0
  ready = 0
  worker: RawThread

proc receive(arg: pointer) {.nimcall.} =
  while atomicLoad(ready, moAcquire) == 0: cpuRelax()
  echo message

proc main {.raises.} =
  create worker, receive, nil
  message = 7
  atomicStore ready, 1, moRelaxed
  join worker

try: main()
except: discard
