# expect: out-of-bounds 8
import std/syncio
proc main =
  var s = newStringOfCap(64)
  s.add "abc, and some more so that it is long"
  let p = beginStore(s, s.len)
  p[0] = 'A'
  p[50] = 'z'
  endStore s
  echo s
main()
