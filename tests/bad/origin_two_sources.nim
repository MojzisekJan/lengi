# expect: uninit-use 18
import std/syncio

type
  Mix {.union.} = object
    whole: int64
    parts: array[4, int16]

proc main =
  let p = cast[ptr int16](alloc(2))
  var a {.noinit.}: Mix
  var b {.noinit.}: Mix
  a.parts[0] = 0'i16
  b.parts[0] = 0'i16
  copyMem addr a.parts[1], p, 2           # now `a` has bytes of the block beside its own
  dealloc p
  let both = a.whole and b.whole
  if both == 0'i64: echo "zero"

main()
