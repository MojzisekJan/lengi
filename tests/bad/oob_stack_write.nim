# expect: out-of-bounds 6
import std/syncio

proc fill(p: ptr UncheckedArray[int]; n: int) =
  for i in 0..n:
    p[i] = i

proc main =
  var a = [0, 0, 0]
  fill(cast[ptr UncheckedArray[int]](addr a), a.len)
  echo a[2]

main()
