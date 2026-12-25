# Deep in a thread, but it comes to an end and fits into the stack of the thread.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

var
  worker: RawThread
  total = 0

proc sum(n: int): int {.noinline.} =
  if n == 0: 0 else: n + sum(n - 1)

proc work(arg: pointer) {.nimcall.} = total = sum(60000)

proc main {.raises.} =
  create worker, work, nil
  join worker
  echo total

try: main()
except: discard
