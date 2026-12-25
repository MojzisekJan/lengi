# A freed block is taken again by the next request of the same size.
import std/syncio

proc main =
  var sum = 0
  for i in 1..1000:
    let p = cast[ptr int](alloc(sizeof(int)))
    p[] = i
    sum = sum + p[]
    dealloc(p)
  echo sum

main()
