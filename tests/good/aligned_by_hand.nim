# lengi: --many-seeds:4
# An arena in a byte array that computes the aligned addresses itself.
import std/syncio
type Arena = object
  used: int
  bytes: array[256, uint8]

proc take(a: var Arena; size, align: int): pointer =
  let start = cast[uint](addr a.bytes[a.used])
  let place = (start + uint(align - 1)) and not uint(align - 1)
  a.used += int(place - start) + size
  result = cast[pointer](place)

proc main() =
  var arena = default(Arena)
  let a = cast[ptr uint8](arena.take(1, 1))
  let b = cast[ptr int](arena.take(8, 8))
  let c = cast[ptr uint16](arena.take(2, 2))
  let d = cast[ptr float](arena.take(8, 8))
  a[] = 1'u8
  b[] = 2
  c[] = 3'u16
  d[] = 4.5
  echo a[], " ", b[], " ", c[], " ", d[]

  var local = default(array[64, uint8])
  let first = (cast[uint](addr local) + 7'u) and not 7'u
  let numbers = cast[ptr UncheckedArray[int]](first)
  for i in 0 ..< 7: numbers[i] = i * i
  echo numbers[6]
main()
