# expect: invalid-pointer 9
# The sum of two addresses is in no block.
import std/syncio

proc main =
  let a = cast[int](alloc0(8))
  let b = cast[int](alloc0(8))
  let sum = a + b
  echo cast[ptr int](sum)[]
main()
