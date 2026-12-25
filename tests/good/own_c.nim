# A C file of the program: control flow, structs, callbacks, variable arguments.
import std / syncio

{.compile: "c/own_c.c".}

type
  Point {.bycopy.} = object
    x, y: cint
  Visit = proc (x: cint; data: pointer): cint {.cdecl.}

proc cAdd(a, b: cint): cint {.importc: "c_add".}
proc cMiddle(a, b: Point): Point {.importc: "c_middle".}
proc cVisit(n: cint; f: Visit; data: pointer): cint {.importc: "c_visit".}
proc cChecks(): cint {.importc: "c_checks".}
proc cCount(): cint {.importc: "c_count".}
var cShared {.importc: "c_shared".}: cint

proc double(x: cint): cint {.exportc: "nim_double", cdecl.} = x * 2

proc sum(x: cint; data: pointer): cint {.cdecl.} =
  let p = cast[ptr cint](data)
  p[] = p[] + x
  result = p[]

echo cAdd(40, 2)
let m = cMiddle(Point(x: 0, y: 10), Point(x: 10, y: 30))
echo m.x, " ", m.y
var total: cint = 0
echo cVisit(5, sum, addr total), " ", total
cShared = 7
echo cCount(), " ", cCount(), " ", cShared
echo cChecks()
