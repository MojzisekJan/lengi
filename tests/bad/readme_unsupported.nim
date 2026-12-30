# expect: unsupported 4
import std/syncio
proc work(x: int) =
  {.emit: "return;".}
  echo x
work 1
