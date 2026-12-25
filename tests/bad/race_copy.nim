# expect: data-race 14
# An object is copied while another thread fills it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

type Point = object
  x, y, z: int
var
  shared = Point(x: 1, y: 2, z: 3)
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  # only one field
  shared.z = 4

proc main {.raises.} =
  let p = addr shared
  create worker, work, nil
  join worker
  echo p[].x
  create worker, work, nil
  var copy = p[]
  echo copy.x + copy.z
  join worker

try: main()
except: discard
