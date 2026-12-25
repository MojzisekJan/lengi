# Sums of products. clang uses one rounding for both operations on ARM64, but not for all forms of the expression.
import std/syncio

type Pair = object
  x, y: float
  s, t: float32

proc twice(x: float): float {.noinline.} = x * 1.1
proc half(x: float32): float32 {.noinline.} = x * 0.3'f32

proc bits(x: float): uint64 = cast[uint64](x)
proc bits(x: float32): uint64 = uint64(cast[uint32](x))

proc wide(a, b, c, d: float; f, g: float32; p: ptr Pair; list: array[3, float]): uint64 {.noinline.} =
  result = 0
  template add(e: untyped) = result = result * 31'u64 + bits(e)
  add a * b + c
  add a * b - c
  add c + a * b
  add c - a * b
  add a * b + c * d
  add a * b - c * d
  add -(a * b) + c
  add -(a * b) - c
  add c - -(a * b)
  add (-a) * b + c
  add a * (b + c * d) - d
  add (a + b) * (c - d) + a * a
  add a * b * c + d
  add a / b * c + d
  add a * b / c + d
  add a * 3.0 + 0.1
  add 0.1 - 0.7 * a
  add p.x * p.y + p.x
  add p.y - list[1] * list[2]
  add twice(a) * b + twice(c)
  add twice(a) + twice(b) * twice(c)
  add float(f) * b + c
  add a * b + float(g)
  add float(f * g) + c
  add float(f) * float(g) + c
  add float(int(a) * int(b)) + c
  let product = a * b
  add product + c
  let kept = product * d
  add kept * kept + product
  var x = a
  x += b * c
  add x
  x -= x * d
  add x

proc narrow(a, b, c, d: float32; p: ptr Pair): uint64 {.noinline.} =
  result = 0
  template add(e: untyped) = result = result * 31'u64 + bits(e)
  add a * b + c
  add c - a * b
  add a * b - c * d
  add -(a * b) + c
  add a * 3'f32 + 0.1'f32
  add p.s * p.t - p.s
  add half(a) * b + half(c)
  add float32(float(a) * float(b)) + c
  add float32(float(a) * float(b) + float(c))
  add float32(a * float32(0.7) + d)
  let product = a * b
  add product + c

proc main =
  var x = 0.1
  for i in 1 .. 40:
    let y = x * 1.7 + 0.013
    let z = 1.0 / (y + 0.3)
    let w = y - z * 0.9
    var pair = Pair(x: z, y: w, s: float32(y), t: float32(z))
    echo wide(x, y, z, w, float32(x), float32(z), addr pair, [x, y, w]), " ",
      narrow(float32(x), float32(y), float32(z), float32(w), addr pair)
    x = x * 0.93 + 0.11

main()
