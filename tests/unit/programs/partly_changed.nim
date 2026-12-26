import std/syncio

type
  Item = object
    a, b: int32
    n: int

proc change(p: ptr Item) {.noinline.} =
  var one {.noinit.}: Item
  one.a = 5
  cast[ptr int](p)[] = cast[ptr int](addr one)[]

proc use(item: var Item; p: ptr Item): int {.noinline.} =
  change p
  result = int(item.a)

proc main() =
  var item {.noinit.}: Item
  echo use(item, addr item)

main()
