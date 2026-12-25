# expect: leak 9
import std/syncio
type
  Node = ref object
    value: int
    other: nil Node

proc work() =
  let a = Node(value: 1)
  let b = Node(value: 2, other: a)
  a.other = b
  echo a.value + b.value

work()
