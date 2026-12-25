# Addresses of two blocks mixed by arithmetic with an overflow check, by atomic operations and in a proc pointer.
import std/[syncio, atomics]

proc double(x: int): int = 2 * x

proc main =
  let a = cast[int](alloc0(16))
  let b = cast[int](alloc0(16))
  let distance = b - a
  cast[ptr int](distance + a)[] = 5
  echo cast[ptr int](b)[]
  var place = a
  discard atomicFetchAdd(place, distance)
  copyMem(cast[pointer](place + 8), cast[pointer](place), 8)
  echo cast[ptr int](b + 8)[], " ", cast[ptr uint8](distance + a + 8)[]
  let code = cast[int](double)
  let secret = code xor a
  echo cast[proc (x: int): int {.nimcall.}](secret xor a)(21)
  cast[ptr pointer](distance + a)[] = cast[pointer](place xor 0)
  dealloc(cast[pointer](place))
  dealloc(cast[pointer](a))
main()
