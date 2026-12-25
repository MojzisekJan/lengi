# expect: data-race 23
# `pthread_exit` releases a variable that the main thread has written, and nothing orders the two.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
import std / posix / posix

proc threadExit(res: nil pointer) {.importc: "pthread_exit".}

var
  worker: RawThread
  place {.noinit.}: ptr int

proc nap(us: int) =
  var ts = Timespec(tv_sec: Time(0), tv_nsec: clong(us * 1000))
  var rest = Timespec()
  discard nanosleep(ts, rest)

proc leaveNow() {.noinline.} =
  var own = 2
  nap 50
  # long after the write
  if own > 0:
    threadExit nil

proc work(arg: pointer) {.nimcall.} =
  var x = 1
  atomicStoreN(addr place, addr x, ATOMIC_RELEASE)
  leaveNow()

proc main {.raises.} =
  create worker, work, nil
  nap 20
  atomicLoadN(addr place, ATOMIC_ACQUIRE)[] = 5
  join worker

try: main()
except: discard
