# expect: bad-call 14
{.feature: "assumeSync".}
import std/rawthreads

var worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  discard

proc main {.raises.} =
  create worker, work, nil
  join worker
  # the handle is no longer valid
  join worker

try: main()
except: discard
