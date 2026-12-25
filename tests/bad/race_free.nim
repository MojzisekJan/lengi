# expect: data-race 24
# The worker has read the block, but nothing says so to the thread that frees it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
import std / posix / posix

var worker: RawThread

proc nap(us: int) =
  var ts = Timespec(tv_sec: Time(0), tv_nsec: clong(us * 1000))
  var rest = Timespec()
  discard nanosleep(ts, rest)

proc work(arg: pointer) {.nimcall.} =
  if cast[ptr int](arg)[] != 5: echo "wrong"

proc main {.raises.} =
  let p = cast[ptr int](alloc(sizeof(int)))
  p[] = 5
  create worker, work, p
  nap 50
  # long after the read
  if true:
    dealloc p
  join worker

try: main()
except: discard
