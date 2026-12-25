# expect: use-after-free 21
import std/syncio

type Item = object
  value: int

proc newItem(value: int): ptr Item =
  result = cast[ptr Item](alloc0(sizeof(Item)))
  result.value = value

proc drop(item: ptr Item) = dealloc item

proc discount(item: ptr Item) {.inline.} =
  if item.value > 10: drop item

proc main =
  let a = newItem(5)
  let b = newItem(20)
  discount a
  discount b
  echo a.value + b.value
  drop a

main()
