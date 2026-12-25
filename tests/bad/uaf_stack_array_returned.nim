# expect: use-after-free 12
import std/syncio

proc squares(n: int): ptr UncheckedArray[int] {.noinline.} =
  var a = [0, 0, 0, 0]
  for i in 0..3:
    a[i] = i * n
  result = cast[ptr UncheckedArray[int]](addr a[0])

proc main =
  let p = squares(4)
  p[2] = 1
  echo "written"

main()
