# expect: misaligned 14
# An object is passed by value from an address that is not a multiple of its alignment.
import std/syncio
type Pair = object
  a, b: int

proc change(x: sink Pair): int =
  var y = x
  y.a = 1
  result = y.a + y.b

proc main =
  let p = cast[uint](alloc0(64))
  echo change(cast[ptr Pair](p + 1'u)[])
  dealloc(cast[pointer](p))
main()
