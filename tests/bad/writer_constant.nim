# expect: out-of-bounds 10
import std/syncio

const Places = [1, 2, 300, 4]

proc main =
  let p = cast[ptr UncheckedArray[int]](alloc0(64))
  var last = 0
  while last < 2: last = last + 1
  echo p[Places[last]]

main()
