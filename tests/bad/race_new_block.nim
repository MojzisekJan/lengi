# expect: data-race 15
# The address of a new block reaches the other thread, but not the zeros in it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  place = 0
  worker: RawThread

proc show(arg: pointer) {.nimcall.} =
  var p = 0
  while p == 0:
    p = atomicLoad(place, moRelaxed)
    cpuRelax()
  echo cast[ptr int](p)[]

proc main {.raises.} =
  create worker, show, nil
  let p = alloc0(sizeof(int))
  atomicStore place, cast[int](p), moRelaxed
  join worker
  dealloc p

try: main()
except: discard
