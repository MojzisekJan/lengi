# expect: misaligned 9
# Copies an object from an address that is not a multiple of its alignment.
import std/syncio
type Pair = object
  a, b: int
proc main =
  let p = cast[uint](alloc0(64))
  let q = cast[ptr Pair](p + 1'u)
  let x = q[]
  echo x.a + x.b
  dealloc(cast[pointer](p))
main()
