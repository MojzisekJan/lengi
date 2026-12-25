# expect: leak 6
# The same leak 30 times, and one more from the other call of the same proc.
import std/syncio

proc newBlock(): ptr int =
  result = cast[ptr int](alloc0(8))

proc main =
  var sum = 0
  for i in 1..30:
    let p = newBlock()
    sum += p[]
  let last = newBlock()
  echo sum + last[]

main()
