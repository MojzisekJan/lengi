# expect: out-of-bounds 12
# compile: --boundchecks:off
import std/syncio

type T = object
  a: array[4, int]
  b: int

proc main =
  var t = T(a: [1, 2, 3, 4], b: 5)
  for i in 1 .. 4:
    echo t.a[i]     # the last one is `b`, inside the same variable

main()
