# expect: misaligned 10
import std/syncio

proc main =
  # a packet: one byte of type, then a 32 bit length
  let packet = cast[ptr UncheckedArray[uint8]](alloc0(16))
  packet[0] = 1'u8
  packet[1] = 9'u8
  let length = cast[ptr uint32](addr packet[1])
  echo length[]
  dealloc(packet)

main()
