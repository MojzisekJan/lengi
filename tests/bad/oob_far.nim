# expect: out-of-bounds 8
import std/syncio

proc main =
  # far enough to land in other blocks of the native heap
  let a = cast[ptr UncheckedArray[int]](alloc0(64))
  let b = cast[ptr UncheckedArray[int]](alloc0(64))
  a[20] = 7
  echo b[0]
  dealloc(a)
  dealloc(b)

main()
