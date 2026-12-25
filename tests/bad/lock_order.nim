# expect: lock-order 18
# The second thread sleeps first, so this run does not hang. Without the sleep it can.
import std / [rawthreads, locks]
import std / posix / posix

var first, second: Lock

proc one(arg: pointer) {.nimcall.} =
  withLock first:
    withLock second: discard

proc other(arg: pointer) {.nimcall.} =
  var pause = Timespec(tv_sec: Time(0), tv_nsec: clong(1_000_000))
  var left = default(Timespec)
  discard nanosleep(pause, left)
  acquire second
  {.cast(assumeSync).}:
    acquire first
  release first
  release second

proc main() {.raises.} =
  initLock first
  initLock second
  var a, b: RawThread
  create a, one, nil
  create b, other, nil
  join a
  join b

try: main()
except: discard
