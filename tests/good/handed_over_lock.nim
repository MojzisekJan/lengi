# A thread releases the lock that another one took, while the main thread waits for it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks, os]

var
  guard: Lock
  a, b: RawThread

proc taker(arg: pointer) {.nimcall.} =
  acquire guard

proc giver(arg: pointer) {.nimcall.} =
  sleep 20
  release guard

proc main {.raises.} =
  initLock guard
  create a, taker, nil
  sleep 10
  create b, giver, nil
  acquire guard
  join a
  join b
  echo "main has the lock"
  release guard

try: main()
except: discard
