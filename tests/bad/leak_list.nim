# expect: leak 12
# The head of a list is lost, and with it all nodes.
import std/syncio

type Node = object
  value: int
  next: nil ptr Node

proc newList(n: int): nil ptr Node =
  result = nil
  for i in 1..n:
    let node = cast[ptr Node](alloc(sizeof(Node)))
    node[] = Node(value: i, next: result)
    result = node

proc main =
  let list = newList(100)
  echo list != nil

main()
