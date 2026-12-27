## A block with an alignment of 32: the distance to its start is computed from the address and stored in 2 bytes before it.
import std/syncio

proc newAligned(size: int): pointer =
  let base = alloc(size + 33)
  let offset = 32 - (cast[int](base) and 31)
  cast[ptr uint16](cast[int](base) +% offset -% 2)[] = uint16(offset)
  result = cast[pointer](cast[int](base) +% offset)

proc freeAligned(p: pointer) =
  let offset = cast[ptr uint16](cast[int](p) -% 2)[]
  dealloc cast[pointer](cast[int](p) -% int(offset))

for size in 1 .. 40:
  let p = newAligned(size)
  if (cast[int](p) and 31) != 0: quit "not aligned"
  cast[ptr UncheckedArray[byte]](p)[size - 1] = 7'u8
  freeAligned p
let p = newAligned(8)
echo cast[int](p) - (cast[int](p) -% 5)
freeAligned p
