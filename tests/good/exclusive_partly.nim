# lengi: --exclusive
import std / syncio

# A value with some bytes that were never set is stored through the parameter.

type
  Item = object
    a, b: int32
    n: int
  Box = ref object
    item: Item

proc fill(item: var Item): int {.noinline.} =
  var one {.noinit.}: Item
  one.a = 5
  cast[ptr int](addr item)[] = cast[ptr int](addr one)[]
  result = int(item.a)

let box = Box(item: Item(a: 1, b: 2, n: 3))
echo fill(box.item)
