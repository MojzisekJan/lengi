# expect: use-after-free 16
# The main thread frees the block while the worker still sleeps.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
import std / posix / posix

var worker: RawThread

proc nap(us: int) =
  var ts = Timespec(tv_sec: Time(0), tv_nsec: clong(us * 1000))
  var rest = Timespec()
  discard nanosleep(ts, rest)

proc work(arg: pointer) {.nimcall.} =
  nap 500
  echo cast[ptr int](arg)[]

proc main {.raises.} =
  let p = cast[ptr int](alloc(sizeof(int)))
  p[] = 5
  create worker, work, p
  nap 50
  dealloc p
  join worker

try: main()
except: discard
