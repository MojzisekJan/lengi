# expect: leak 5
import std/syncio

proc main =
  var p = cast[ptr int](alloc(sizeof(int)))
  p[] = 1
  p = cast[ptr int](alloc(sizeof(int)))
  p[] = 2
  echo p[]
  dealloc(p)

main()
