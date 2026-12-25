# expect: leak 9
import std/syncio

type Node = object
  value: int
  next: nil ptr Node

proc sumTo(n: int): int {.noinline.} =
  let node = cast[ptr Node](alloc(sizeof(Node)))
  node[] = Node(value: n, next: nil)
  result = node.value * (node.value + 1) div 2

proc main =
  echo sumTo(10)

main()
