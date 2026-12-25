# expect: out-of-bounds 18
import std/syncio

type
  Ring = object
    items: array[8, int]
    head, count: int

proc put(r: var Ring; x: int) =
  r.items[(r.head + r.count) and 7] = x
  r.count = r.count + 1

proc skipTo(r: var Ring; pos: int) =
  r.head = pos              # must be reduced to 0 .. 7

proc take(r: var Ring): int =
  let p = cast[ptr UncheckedArray[int]](addr r.items[0])
  result = p[r.head]
  r.head = (r.head + 1) and 7
  r.count = r.count - 1

proc main =
  let r = cast[ptr Ring](alloc0(sizeof(Ring)))
  for i in 1..5: put r[], i
  skipTo r[], 20
  echo "skipped"
  echo take(r[])
  dealloc r

main()
