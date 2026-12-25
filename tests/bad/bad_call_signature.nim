# expect: bad-call 8
import std/syncio

proc scale(x: float; factor: float): float {.noinline.} = x * factor

proc main =
  let f = cast[proc (x: int): int {.nimcall.}](scale)
  echo f(3)

main()
