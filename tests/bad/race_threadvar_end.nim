# expect: data-race 25
# The main thread writes a thread variable while its thread may already have ended.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
import std / posix / posix

var
  worker: RawThread
  place {.noinit.}: ptr int
  mine {.threadvar.}: int

proc nap(us: int) =
  var ts = Timespec(tv_sec: Time(0), tv_nsec: clong(us * 1000))
  var rest = Timespec()
  discard nanosleep(ts, rest)

proc work(arg: pointer) {.nimcall.} =
  mine = 1
  atomicStoreN(addr place, addr mine, ATOMIC_RELEASE)
  nap 50

proc main {.raises.} =
  create worker, work, nil
  nap 20
  atomicLoadN(addr place, ATOMIC_ACQUIRE)[] = 5
  join worker
  echo "done"

try: main()
except: discard
