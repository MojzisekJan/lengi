# lengi: --leaks
# One pointer in a block from alloc counts twice, by its assignment and by GC_ref. Both are released.
import std/syncio
type
  Node = ref object
    value: int
  Owner = object
    node: nil Node

proc newOwner(n: Node): ptr Owner =
  result = cast[ptr Owner](alloc0(sizeof(Owner)))
  result.node = n
  GC_ref n

proc free(o: ptr Owner) =
  let n = o.node
  if n != nil: GC_unref n
  o.node = nil
  dealloc o

proc main =
  let o = newOwner(Node(value: 7))
  let n = o.node
  if n != nil: echo n.value
  free o

main()
