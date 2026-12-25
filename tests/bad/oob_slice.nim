# expect: out-of-bounds 7
import std/syncio

proc total(a: openArray[int]): int =
  result = 0
  for i in 0..<a.len:
    result = result + a[i]

proc main =
  let p = cast[ptr UncheckedArray[int]](alloc(4 * sizeof(int)))
  for i in 0..3:
    p[i] = i
  echo total(toOpenArray(p, 1, 4))
  dealloc(p)

main()
