# expect: changed-param 26
# lengi: --exclusive
import std / syncio

# The location has pointers, but none of them leads back to it. The proc gets the second name from its caller.

type
  Name = ref object
    text: string
  Item = object
    name: Name
    links: seq[Name]
    count: int
  Box = ref object
    items: seq[Item]

proc nth(box: var Box; i: int): var Item {.noinline.} = box.items[i]

proc reset(box: Box) {.noinline.} =
  var b = box
  nth(b, 0).count = 0

proc take(item: var Item; box: Box): int {.noinline.} =
  echo item.name.text, item.links.len
  reset box
  result = item.count

let name = Name(text: "a")
let box = Box(items: @[Item(name: name, links: @[name], count: 3)])
echo take(box.items[0], box)
