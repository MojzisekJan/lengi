# expect: out-of-bounds 10
import std/syncio
proc main =
  var s = newSeqUninit[int](4)
  for i in 0 ..< 4: s[i] = i
  let p = cast[ptr UncheckedArray[int]](addr s[0])
  s.setLen 0
  s.add 10
  echo p[0]
  echo p[3]
main()
