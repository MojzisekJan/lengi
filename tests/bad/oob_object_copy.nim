# expect: out-of-bounds 12
import std/syncio

type
  Small = object
    a, b: int32
  Large = object
    a, b, c: int32

proc main =
  let s = cast[ptr Small](alloc0(sizeof(Small)))
  let copy = cast[ptr Large](s)[]
  echo copy.a
  dealloc(s)

main()
