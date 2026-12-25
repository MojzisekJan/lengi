# expect: null-access 18
# lengi: --all-orders
{.feature: "assumeSync".}
# An error of depth three: the second thread has to run between each two steps of the first one.
import std / [rawthreads, atomics]
var state = 0
proc first(arg: pointer) {.nimcall.} =
  for i in 0 ..< 20: discard atomicLoad(state)
  atomicStore state, 1
  for i in 0 ..< 20: discard atomicLoad(state)
  atomicStore state, 3
proc second(arg: pointer) {.nimcall.} =
  for i in 0 ..< 10: discard atomicLoad(state)
  if atomicLoad(state) == 1:
    for i in 0 ..< 10: discard atomicLoad(state)
    if atomicLoad(state) == 3:
      let p = cast[ptr int](0)
      p[] = 1
proc main() {.raises.} =
  var a, b: RawThread
  create a, first, nil
  create b, second, nil
  join a
  join b
try: main()
except: discard
