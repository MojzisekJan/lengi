# expect: data-race 10
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
type Point = object
  x, y: int
var place = Point(x: 1, y: 2)
# Gets both numbers by value and reads one. A proc that changes nothing gets no copy in lengi.
proc first(p: Point): int {.noinline.} = p.x
proc read(arg: pointer) {.nimcall.} = discard first(place)
proc change(arg: pointer) {.nimcall.} = place.y = 5
proc main {.raises.} =
  var a, b: RawThread
  create a, read, nil
  create b, change, nil
  join a
  join b
try: main()
except: echo "no thread"
