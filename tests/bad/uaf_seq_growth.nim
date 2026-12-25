# expect: use-after-free 9
import std/syncio

proc main =
  var s = @[1, 2, 3]
  let first = addr s[0]
  for i in 4..200:
    s.add i
  first[] = 100
  echo s.len

main()
