# expect: out-of-bounds 9
import std/syncio

type Head = object
  a, b: int

proc main =
  let p = cast[ptr Head](alloc(sizeof(Head)))
  zeroMem(p, sizeof(Head) + 8)
  echo p.a
  dealloc(p)

main()
