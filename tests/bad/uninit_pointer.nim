# expect: uninit-use 11
import std/syncio

type Node = object
  value: int
  next: unchecked ptr Node

proc main =
  let n = cast[ptr Node](alloc(sizeof(Node)))
  n.value = 1
  echo n.next.value
  dealloc(n)

main()
