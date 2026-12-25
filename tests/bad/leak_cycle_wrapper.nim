# expect: leak 9
# Both blocks come from one line, only the callers tell them apart.
import std/syncio
type Node = ref object
  value: int
  other: nil Node

proc newNode(value: int): Node =
  result = Node(value: value)

proc work() =
  let a = newNode(1)
  let b = newNode(2)
  a.other = b
  b.other = a
  echo a.value + b.value

work()
