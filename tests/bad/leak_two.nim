# expect: leak 6
# Two blocks that have nothing to do with each other.
import std/syncio

proc main =
  let a = cast[ptr int](alloc0(8))
  let b = cast[ptr array[2, int]](alloc0(16))
  echo a[] + b[][1]

main()
