# expect: bad-call 12
# The same call goes to a proc of the right type first.
import std/syncio

proc double(x: int): int {.noinline.} = x * 2
proc scale(x: float; factor: float): float {.noinline.} = x * factor

proc main =
  var f: proc (x: int): int {.nimcall.} = double
  for i in 0 ..< 4:
    if i == 3: f = cast[proc (x: int): int {.nimcall.}](scale)
    echo f(i)

main()
