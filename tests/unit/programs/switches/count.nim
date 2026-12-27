# Two threads count without an update in one step, so a number gets lost.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var total: int

proc count(arg: pointer) {.nimcall.} =
  for _ in 1..60:
    let old = atomicLoad(total)
    atomicStore total, old + 1

proc main(): int {.raises.} =
  var a, b: RawThread
  create a, count, nil
  create b, count, nil
  join a
  join b
  result = if total == 120: 0 else: 3

var code = 4
try: code = main()
except: echo "no thread"
echo "code ", code
quit code
