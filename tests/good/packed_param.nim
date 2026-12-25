# An object by value that is a field of a packed object. The proc must get an aligned copy.
import std/syncio
type
  Pair = object
    x, y: int
  Packet {.packed.} = object
    tag: uint8
    data: Pair
proc sum(p: Pair): int {.noinline.} = p.x + p.y
proc main =
  var m = Packet(tag: 1'u8, data: Pair(x: 12, y: 30))
  echo sum(m.data)
main()
