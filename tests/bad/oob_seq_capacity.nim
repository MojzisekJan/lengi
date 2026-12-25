# expect: out-of-bounds 8
import std/syncio

proc main =
  var s = newSeq[int](3)
  let p = cast[ptr UncheckedArray[int]](addr s[0])
  p[2] = 1
  p[3] = 2
  echo s[2]

main()
