# The order comes from the sleeping times.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]
import std / posix / posix

var
  guard: Lock
  order = ""
  workers: array[3, RawThread]

proc nap(ms: int) =
  var ts = Timespec(tv_sec: Time(ms div 1000), tv_nsec: clong((ms mod 1000) * 1_000_000))
  var rest = Timespec()
  discard nanosleep(ts, rest)

proc work(arg: pointer) {.nimcall.} =
  let n = cast[int](arg)
  nap(400 - n * 100)
  acquire guard
  order.add $n
  release guard

proc main {.raises.} =
  initLock guard
  for i in 0..<3: create workers[i], work, cast[pointer](i + 1)
  for i in 0..<3: join workers[i]
  echo order

try: main()
except: echo "no thread"
