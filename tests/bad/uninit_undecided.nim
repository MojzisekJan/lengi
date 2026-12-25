# expect: uninit-use 12
# The bytes that are set are equal, so the others decide.
import std/syncio

proc main() =
  let a = cast[ptr UncheckedArray[uint8]](alloc(8))
  let b = cast[ptr UncheckedArray[uint8]](alloc(8))
  a[0] = 1'u8
  b[0] = 1'u8
  let x = cast[ptr uint64](a)
  let y = cast[ptr uint64](b)
  if x[] == y[]: echo "equal"
  dealloc a
  dealloc b

main()
