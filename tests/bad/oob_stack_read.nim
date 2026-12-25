# expect: out-of-bounds 7
import std/syncio

proc sum(p: ptr UncheckedArray[int]; n: int): int =
  result = 0
  for i in 0..<n:
    result = result + p[i]

proc main =
  var a = [1, 2, 3, 4]
  echo sum(cast[ptr UncheckedArray[int]](addr a[0]), 5)

main()
