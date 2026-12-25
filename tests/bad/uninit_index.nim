# expect: uninit-use 9
import std/syncio

proc main =
  let index = cast[ptr UncheckedArray[int]](alloc(2 * sizeof(int)))
  let data = cast[ptr UncheckedArray[int]](alloc0(2 * sizeof(int)))
  index[0] = 1
  echo data[index[0]]
  echo data[index[1]]
  dealloc(index)
  dealloc(data)

main()
