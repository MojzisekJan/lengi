# Bools and enums with holes and negative values, in memory, in sets and in case objects, and unset ones that are copied.
# 0 is allowed in an enum without it, fresh memory holds it.
import std/syncio
type
  Color = enum red, green, blue
  Holes = enum first = 1, second = 5, last = 300
  Signed = enum below = -3, above = 4
  Shape = object
    case kind: Color
    of red: size: int
    of green: flag: bool
    of blue: hole: Holes
  Pair = object
    flag: bool
    color: Color
    signed: Signed

proc show(p: ptr Pair) = echo p.flag, " ", ord(p.color), " ", ord(p.signed)
proc show(p: ptr Shape) =
  case p.kind
  of red: echo p.size
  of green: echo p.flag
  of blue: echo ord(p.hole)

var pairs = @[Pair(flag: true, color: blue, signed: below), Pair(flag: false, color: red, signed: above)]
for i in 0 ..< pairs.len: show addr pairs[i]
var shapes = @[Shape(kind: red, size: 7), Shape(kind: green, flag: true), Shape(kind: blue, hole: last)]
for i in 0 ..< shapes.len: show addr shapes[i]

var colors = {red, blue}
let c = addr colors
for x in Color: echo x in c[]
c[].incl green
echo green in c[]

let raw = cast[ptr UncheckedArray[Pair]](alloc(2 * sizeof(Pair)))
raw[1] = raw[0]
raw[0].flag = pairs[1].flag
raw[1].flag = raw[0].flag
echo raw[1].flag
dealloc raw

var byte = 1'u8
echo cast[ptr bool](addr byte)[]

let zeroed = cast[ptr Holes](alloc0(sizeof(Holes)))
echo ord(zeroed[])
dealloc zeroed
