# A pointer is copied byte by byte and is still valid.
import std/syncio

proc main =
  let target = cast[ptr int](alloc(sizeof(int)))
  target[] = 42
  var a = target
  var b: unchecked ptr int = nil
  let src = cast[ptr UncheckedArray[uint8]](addr a)
  let dest = cast[ptr UncheckedArray[uint8]](addr b)
  for i in 0..7:
    dest[i] = src[i]
  echo b[]
  var list = @[target, target]
  let other = list
  echo other[1][]
  dealloc(target)

main()
