# expect: misaligned 11
import std/syncio

type Pair = object
  a: int16
  b: int64

proc main =
  let p = cast[int](alloc0(64))
  let pair = cast[ptr Pair](p + 2)
  echo pair.b
  dealloc(cast[pointer](p))

main()
