# A header and its elements in one block.
import std/syncio

type Buffer = object
  len, cap: int
  data: UncheckedArray[int16]

proc newBuffer(cap: int): ptr Buffer =
  result = cast[ptr Buffer](alloc(sizeof(Buffer) + cap * sizeof(int16)))
  result.len = 0
  result.cap = cap

proc add(b: ptr Buffer; x: int16) =
  if b.len < b.cap:
    b.data[b.len] = x
    b.len = b.len + 1

proc main =
  let b = newBuffer(5)
  for i in 1..9:
    b.add int16(i)
  var sum = 0'i16
  for i in 0..<b.len:
    sum = sum + b.data[i]
  echo b.len, " ", sum
  dealloc(b)

main()
