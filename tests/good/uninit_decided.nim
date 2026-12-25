# `==` has a defined result if two bytes that are set differ, whatever the unset ones are.
import std/syncio

proc main() =
  var s = newStringOfCap(100)
  s.add "ab"
  echo s.isOom                     # compares the first word of the string, only its length and 2 characters are set

  let a = cast[ptr UncheckedArray[uint8]](alloc(8))
  let b = cast[ptr UncheckedArray[uint8]](alloc(8))
  a[0] = 1'u8
  b[0] = 2'u8
  let x = cast[ptr uint64](a)
  let y = cast[ptr uint64](b)
  echo x[] == y[], " ", x[] != y[]
  if x[] == y[]: echo "equal"
  if x[] != 2'u64: echo "not 2"
  echo (not x[]) and 0xff'u64
  dealloc a
  dealloc b

main()
