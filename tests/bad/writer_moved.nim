# expect: null-access 19
import std/syncio

type
  Node = object
    value: int
    next: ptr Node
  Queue = object
    head: ptr Node

proc main =
  let q = cast[ptr Queue](alloc0(sizeof(Queue)))
  let first = cast[ptr Node](alloc0(sizeof(Node)))
  let other = cast[ptr Node](alloc0(sizeof(Node)))
  q.head = first
  let next = q.head.next
  q.head = other            # so the nil can no longer be found by reading `q.head.next` again
  echo "moved"
  echo next.value

main()
