# expect: deadlock 21
# The signal comes before anyone waits, and the condition is not checked.
{.feature: "assumeSync".}
import std / [rawthreads, locks]

var
  guard: Lock
  cond: Cond
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  acquire guard
  signal cond
  release guard

proc main {.raises.} =
  create worker, work, nil
  join worker
  acquire guard
  # nobody is left to signal
  wait cond, guard
  release guard

try: main()
except: discard
