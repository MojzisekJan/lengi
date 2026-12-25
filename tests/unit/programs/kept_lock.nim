## The thread ends with the lock if there is an input. The report is made while the program still runs.
{.feature: "assumeSync".}
import std / [rawthreads, locks, syncio]

var guard: Lock
var worker: RawThread
var text = ""

proc add(arg: pointer) {.nimcall.} =
  acquire guard
  if text.len > 0: return
  release guard

proc main() {.raises.} =
  text = readAll(stdin)
  create worker, add, nil
  join worker
  if text.len > 3: echo "long"

try: main()
except: quit "cannot read"
