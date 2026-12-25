# expect: unsupported 4
import std/syncio
proc work(x: int) =
  {.emit: ["(void)", x, ";"].}
work 1
