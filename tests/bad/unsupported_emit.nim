# expect: unsupported 6
import std/syncio

proc main =
  var x = 1
  {.emit: [x, " = 2;"].}
  echo x

main()
