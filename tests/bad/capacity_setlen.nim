# expect: out-of-bounds 7
import std/syncio
proc main =
  var s = @[1, 2, 3, 4]
  let last = addr s[3]
  s.setLen 2
  echo last[]
main()
