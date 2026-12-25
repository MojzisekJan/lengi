# expect: use-after-free 16
import std/syncio

type Node = object
  value: int
  next: nil ptr Node

proc main =
  let a = cast[ptr Node](alloc(sizeof(Node)))
  let b = cast[ptr Node](alloc(sizeof(Node)))
  b[] = Node(value: 2, next: nil)
  a[] = Node(value: 1, next: b)
  dealloc(b)
  let n = a.next
  if n != nil:
    n.value = 3
  dealloc(a)
  echo "done"

main()
