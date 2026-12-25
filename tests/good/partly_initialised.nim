# Copies a block of which only a part was written, and reads only that part.
import std/syncio

type Slot = object
  used: bool
  key: int
  value: int

proc main =
  let slots = cast[ptr UncheckedArray[Slot]](alloc(8 * sizeof(Slot)))
  for i in 0..7:
    slots[i].used = i mod 3 == 0
    if slots[i].used:
      slots[i].key = i
      slots[i].value = i * i
  let copy = cast[ptr UncheckedArray[Slot]](alloc(8 * sizeof(Slot)))
  for i in 0..7:
    copy[i] = slots[i]
  dealloc(slots)
  var sum = 0
  for i in 0..7:
    if copy[i].used:
      sum = sum + copy[i].key * 100 + copy[i].value
  echo sum
  dealloc(copy)

main()
