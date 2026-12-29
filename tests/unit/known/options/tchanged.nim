# lengi: known changed-param, only with --exclusive
import std/syncio

type
  Item = object
    count: int
  Box = ref object
    items: seq[Item]

proc clear(box: Box) =
  for i in 0 ..< box.items.len: box.items[i].count = 0

proc take(item: var Item; box: Box): int =
  result = item.count
  clear box
  item.count = result - 1

proc main() =
  let box = Box(items: @[Item(count: 3), Item(count: 4)])
  echo take(box.items[0], box)
  echo box.items[0].count

main()
