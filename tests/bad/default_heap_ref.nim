# expect: use-after-free 16
# allocator: default
# The code that frees a ref contains the inner procs of the allocator.
import std/syncio
type
  Node = ref object
    value: int
    parent {.cursor.}: nil Node

proc makeChild(): Node =
  let root = Node(value: 1, parent: nil)
  result = Node(value: 2, parent: root)

proc main =
  let child = makeChild()
  let p = child.parent
  if p != nil: echo p.value

main()
