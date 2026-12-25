# expect: use-after-free 21
# A pointer to a thread variable of a thread that has ended.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

var
  mine {.threadvar.}: int
  leaked: nil ptr int = nil
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  mine = 3
  leaked = addr mine

proc main {.raises.} =
  leaked = addr mine
  create worker, work, nil
  join worker
  # the storage of the thread is gone
  let p = leaked
  if p != nil: echo p[]

try: main()
except: discard
