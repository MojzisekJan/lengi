# expect: use-after-free 10
import std/syncio

proc main =
  let a = cast[ptr UncheckedArray[int]](alloc(2 * sizeof(int)))
  a[0] = 1
  a[1] = 2
  let b = cast[ptr UncheckedArray[int]](realloc(a, 5000 * sizeof(int)))
  b[2] = 3
  echo a[1] + b[2]
  dealloc(b)

main()
