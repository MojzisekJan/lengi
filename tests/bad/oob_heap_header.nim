# expect: out-of-bounds 12
import std/syncio

type Big = object
  a, b, c: int

proc main =
  let p = alloc(2 * sizeof(int))
  let big = cast[ptr Big](p)
  big.a = 1
  big.b = 2
  big.c = 3
  echo big.a
  dealloc(p)

main()
