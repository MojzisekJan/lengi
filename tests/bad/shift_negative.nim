# expect: bad-shift 8
import std/syncio

proc main =
  var value = 1024
  var n = 2
  while value > 0:
    value = value shr n
    dec n
  echo value

main()
