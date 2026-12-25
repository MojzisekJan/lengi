# expect: deadlock 17
# The thread ended with the lock, so nobody is left who could release it.
{.feature: "assumeSync".}
import std / [rawthreads, locks]

var
  guard: Lock
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  acquire guard

proc main {.raises.} =
  create worker, work, nil
  join worker
  # the thread is gone
  acquire guard
  release guard

try: main()
except: discard
