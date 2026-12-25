# Copies objects whose padding was never written: whole, in arrays, by copyMem and through a call.
import std/syncio

type
  Mixed = object
    tag: int8
    value: int64
    small: int16
  Outer = object
    first: bool
    inner: Mixed
    last: char

proc make(i: int): Outer {.noinline.} =
  result = Outer(first: i > 1, inner: Mixed(tag: int8(i), value: i * 1000, small: int16(-i)), last: 'z')

proc show(o: Outer) =
  echo o.first, " ", o.inner.tag, " ", o.inner.value, " ", o.inner.small, " ", o.last

proc main =
  let heap = cast[ptr UncheckedArray[Outer]](alloc(3 * sizeof(Outer)))
  for i in 0..2:
    heap[i] = make(i)
  var local = heap[1]
  show(local)
  let other = cast[ptr UncheckedArray[Outer]](alloc(3 * sizeof(Outer)))
  copyMem(other, heap, 3 * sizeof(Outer))
  dealloc(heap)
  show(other[2])
  local = other[0]
  show(local)
  dealloc(other)

main()
