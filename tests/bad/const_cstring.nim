# expect: write-to-const 6
import std/syncio

proc main =
  var s = cstring"literal"
  s[0] = 'L'
  echo s

main()
