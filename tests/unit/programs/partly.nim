import std/syncio

proc main() =
  let a = cast[ptr UncheckedArray[uint8]](alloc(8))
  let b = cast[ptr UncheckedArray[uint8]](alloc(8))
  a[0] = 7'u8
  a[1] = 9'u8
  cast[ptr uint64](b)[] = cast[ptr uint64](a)[]   # 2 of the 8 bytes are initialised
  echo b[0], " ", b[1]
  dealloc a
  dealloc b

main()
