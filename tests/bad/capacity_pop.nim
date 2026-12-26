# expect: out-of-bounds 9
import std/syncio
proc main =
  var s = @[1, 2, 3, 4]
  let last = addr s[3]
  discard s.pop()
  discard s.pop()
  s.add 7           # no new buffer, and the item 3 is still not there
  last[] = 9
  echo s.len
main()
