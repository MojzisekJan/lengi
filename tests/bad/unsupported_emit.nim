# expect: unsupported 7
import std/syncio

proc main =
  var x = 1
  while x < 5:
    {.emit: [x, " = 2; break;"].}
  echo x

main()
