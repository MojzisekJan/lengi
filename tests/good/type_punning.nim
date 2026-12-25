# The bytes of one type read as another, with the right alignment.
import std/syncio

type Bits = object
  low, high: uint32

proc main =
  var x = 0x1122334455667788'u64
  let bytes = cast[ptr UncheckedArray[uint8]](addr x)
  echo bytes[0], " ", bytes[7]
  let halves = cast[ptr Bits](addr x)
  halves.high = 1'u32
  echo x
  let raw = cast[ptr UncheckedArray[uint8]](alloc(16))
  for i in 0..15:
    raw[i] = uint8(i)
  echo cast[ptr uint32](addr raw[4])[], " ", cast[ptr uint16](addr raw[2])[]
  var f = 1.5'f32
  echo cast[ptr uint32](addr f)[]
  dealloc(raw)

main()
