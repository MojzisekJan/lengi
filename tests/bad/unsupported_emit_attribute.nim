# expect: unsupported 7
import std/syncio

proc first() {.noinline.} = echo "first"
proc twice(x: int): int {.noinline.} = x * 2

{.emit: ["extern __typeof__(", first, ") ", first, " __attribute__((constructor));"].}
{.emit: ["extern __typeof__(", twice, ") ", twice, " __attribute__((cold));"].}
echo twice(2)
