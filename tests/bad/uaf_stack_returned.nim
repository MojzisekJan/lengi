# expect: use-after-free 10
import std/syncio

proc smallest(a, b: int): ptr int {.noinline.} =
  var x = if a < b: a else: b
  result = addr x

proc main =
  let p = smallest(3, 4)
  echo p[]

main()
