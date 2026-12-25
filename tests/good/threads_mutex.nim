# A counter behind a lock.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  guard: Lock
  total = 0
  workers: array[4, RawThread]

proc work(arg: pointer) {.nimcall.} =
  let n = cast[int](arg)
  for i in 1..50:
    acquire guard
    total = total + n
    release guard

proc main {.raises.} =
  initLock guard
  for i in 0..<4: create workers[i], work, cast[pointer](i + 1)
  for i in 0..<4: join workers[i]
  echo total

try: main()
except: echo "no thread"
