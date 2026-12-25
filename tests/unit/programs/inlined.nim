import std/syncio

proc getAt[T](p: ptr UncheckedArray[T]; i: int): T =
  result = p[i]

proc main =
  let a = cast[ptr UncheckedArray[int]](alloc0(4 * sizeof(int)))
  stdout.write "half a line"
  echo getAt(a, 4)
  dealloc a

main()
