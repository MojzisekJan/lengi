# One thread takes the lock and ends, another one releases it. A lock of the standard library has no owner.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  guard: Lock
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  acquire guard
  echo "taken"

proc main {.raises.} =
  initLock guard
  for i in 0 ..< 2:
    create worker, work, nil
    join worker
    release guard
  echo tryAcquire(guard)
  release guard

try: main()
except: discard
