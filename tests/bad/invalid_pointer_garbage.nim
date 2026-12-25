# expect: invalid-pointer 14
import std/syncio

type Slot = object
  tag: int
  next: ptr int

proc main =
  # the bytes of the field `next` hold a number, not a pointer
  let raw = cast[ptr UncheckedArray[int]](alloc(sizeof(Slot)))
  raw[0] = 1
  raw[1] = 0x55550000
  let s = cast[ptr Slot](raw)
  echo s.next[]
  dealloc(raw)

main()
