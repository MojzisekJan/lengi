# expect: deadlock 26
# Two locks taken in opposite order. The naps make sure that both threads hold one.
{.feature: "assumeSync".}
import std / [rawthreads, locks]
import std / posix / posix

var
  a, b: Lock
  worker: RawThread

proc nap =
  var ts = Timespec(tv_sec: Time(0), tv_nsec: clong(1_000_000))
  var rest = Timespec()
  discard nanosleep(ts, rest)

proc work(arg: pointer) {.nimcall.} =
  withLock b:
    nap()
    acquire a
    release a

proc main {.raises.} =
  create worker, work, nil
  acquire a
  nap()
  acquire b
  release b
  release a
  join worker

try: main()
except: discard
