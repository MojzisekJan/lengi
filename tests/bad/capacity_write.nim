# expect: out-of-bounds 7
import std/syncio
proc main =
  var s = newSeqOfCap[int](8)
  s.add 1
  let p = cast[ptr UncheckedArray[int]](addr s[0])
  p[3] = 42         # the seq has one item and room for eight
  echo p[0]
main()
