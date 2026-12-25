# expect: deadlock 14
{.feature: "assumeSync".}
import std / [rawthreads, locks]
var guard: Lock
var worker: RawThread

proc save(arg: pointer) {.nimcall.} =
  acquire guard
  release guard

proc main() {.raises.} =
  acquire guard
  create worker, save, nil
  join worker
  release guard

try: main()
except: discard
