# expect: use-after-free 19
import std/syncio

type Node = object
  value: int
  next: unchecked ptr Node

proc newNode(value: int; next: unchecked ptr Node): unchecked ptr Node =
  result = cast[ptr Node](alloc(sizeof(Node)))
  result.value = value
  result.next = next

proc main =
  var head = newNode(1, newNode(2, newNode(3, nil)))
  var sum = 0
  while head != nil:
    sum = sum + head.value
    dealloc(head)
    head = head.next
  echo sum

main()
