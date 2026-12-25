# expect: bad-call 8
import std/syncio

proc add3(a, b, c: int): int {.noinline.} = a + b + c

proc main =
  let f = cast[proc (a, b: int): int {.nimcall.}](add3)
  echo f(1, 2)

main()
