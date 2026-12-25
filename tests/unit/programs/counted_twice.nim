import std/syncio
# The owner of the object is lost. Its one pointer to the object counts twice.
type
  Node = ref object
    value: int
  Owner = object
    node: nil Node

proc main =
  let node = Node(value: 7)
  let owner = cast[ptr Owner](alloc0(sizeof(Owner)))
  owner.node = node
  GC_ref node
  echo node.value

main()
