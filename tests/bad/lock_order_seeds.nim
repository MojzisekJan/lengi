# expect: lock-order 13
# lengi: --many-seeds:200
# Two locks taken in opposite order, which only hangs in some runs.
{.feature: "assumeSync".}
import std / [rawthreads, locks]

var
  a, b: Lock
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  acquire b
  acquire a
  release a
  release b

proc main {.raises.} =
  create worker, work, nil
  for i in 1..20:
    acquire a
    acquire b
    release b
    release a
  join worker

try: main()
except: discard
