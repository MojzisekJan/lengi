# A list, a shared node and a tree of refs.
import std/syncio
{.feature: "lenientnils".}

type
  Node = ref object
    value: int
    next: Node
  Tree = ref object
    left, right: Tree
    name: string

proc insert(t: Tree; name: string): Tree =
  if t == nil: return Tree(left: nil, right: nil, name: name)
  if name < t.name: t.left = insert(t.left, name)
  else: t.right = insert(t.right, name)
  result = t

proc show(t: Tree) =
  if t != nil:
    show(t.left)
    stdout.write t.name
    stdout.write " "
    show(t.right)

proc main =
  var list: Node = nil
  for i in 1..100:
    list = Node(value: i, next: list)
  let shared = list
  var sum = 0
  var it = list
  while it != nil:
    sum = sum + it.value
    it = it.next
  list = nil
  echo sum, " ", shared.next.value
  var root: Tree = nil
  for w in ["m", "c", "x", "a", "d", "z", "n"]:
    root = insert(root, w)
  show(root)
  echo ""

main()
