# expect: uninit-use 22
import std/syncio

type
  Node = object
    value: int
    next: nil ptr Node
  List = object
    first: nil ptr Node

proc newNode(): ptr Node = cast[ptr Node](alloc(sizeof(Node)))

proc push(list: var List; value: int) =
  let n = newNode()
  n.value = value
  if list.first != nil: n.next = list.first
  list.first = n

proc sum(list: List): int =
  result = 0
  var n = list.first
  while n != nil:
    result = result + n.value
    n = n.next

proc main =
  var list = List(first: nil)
  for i in 1..3: push list, i
  echo sum(list)

main()
