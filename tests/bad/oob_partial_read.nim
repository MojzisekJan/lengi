# expect: out-of-bounds 7
import std/syncio

proc main =
  # only the last byte of the read is outside
  let p = cast[ptr UncheckedArray[int32]](alloc0(15))
  let wide = p[3]
  echo wide
  dealloc(p)

main()
