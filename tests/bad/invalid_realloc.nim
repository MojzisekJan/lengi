# expect: invalid-free 6
import std/syncio

proc main =
  var small = [1, 2, 3, 4]
  let big = cast[ptr UncheckedArray[int]](realloc(addr small[0], 800))
  echo big[3]

main()
