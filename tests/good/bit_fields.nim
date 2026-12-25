# Bit fields: signs, neighbours in one unit, a new unit when one is full, copies, and packed objects.
import std/syncio

type
  Flags = object
    a {.bits: 3.}: uint32
    b {.bits: 5.}: int32
    c {.bits: 24.}: uint32
    d {.bits: 1.}: bool
    e {.bits: 12.}: uint16
    tail: uint8
  Tight {.packed.} = object
    x {.bits: 5.}: uint32
    y {.bits: 30.}: uint32
    z {.bits: 13.}: int32

proc show(f: Flags) =
  echo f.a, " ", f.b, " ", f.c, " ", f.d, " ", f.e, " ", f.tail

proc main =
  var f = Flags(a: 5'u32, b: -3'i32, c: 0xabcdef'u32, d: true, e: 4000'u16, tail: 9'u8)
  show f
  f.b = 15'i32
  f.a = 2'u32
  show f
  f.c = f.c + 1'u32
  f.d = not f.d
  f.e = f.e and 0xff'u16
  let g = f
  show g
  echo sizeof(Flags), " ", sizeof(Tight)
  let p = addr f
  p.b = -16'i32
  show p[]
  var t = Tight(x: 31'u32, y: 0x3fffffff'u32, z: -1'i32)
  echo t.x, " ", t.y, " ", t.z
  t.y = 0x2aaaaaaa'u32
  echo t.x, " ", t.y, " ", t.z
  t.z = 1234'i32
  echo t.x, " ", t.y, " ", t.z

main()
