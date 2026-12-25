# A relative pointer: the distance between two blocks, added to the address of the first.
import std/syncio

proc main =
  let a = cast[ptr int](alloc(8))
  let b = cast[ptr int](alloc(8))
  b[] = 7
  a[] = cast[int](b) - cast[int](a)
  let c = cast[ptr int](cast[int](a) + a[])
  echo c == b
  echo c[]
  dealloc(a)
  dealloc(b)
main()
