# Pointers go through integers, are aligned by hand and stored in an array of integers.
import std/syncio

proc alignUp(address, alignment: int): int =
  result = (address + alignment - 1) and not (alignment - 1)

proc main =
  let raw = alloc(64 + 63)
  let aligned = cast[ptr UncheckedArray[int]](alignUp(cast[int](raw), 64))
  for i in 0..7:
    aligned[i] = i * i
  echo cast[int](aligned) mod 64, " ", aligned[7]
  let table = cast[ptr UncheckedArray[int]](alloc(3 * sizeof(int)))
  for i in 0..2:
    table[i] = cast[int](addr aligned[i + 2])
  var sum = 0
  for i in 0..2:
    sum = sum + cast[ptr int](table[i])[]
  echo sum
  dealloc(table)
  dealloc(raw)

main()
