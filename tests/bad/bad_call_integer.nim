# expect: bad-call 8
import std/syncio

proc main =
  var address = 0x1234
  address = address * 16
  let f = cast[proc (x: int): int {.nimcall.}](address)
  echo f(3)

main()
