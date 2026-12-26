import std/syncio

type
  Node = ref object
    value: int
  Tree = object
    kids: seq[Node]

proc keep(t: var Tree; n: Node) {.noinline.} =
  t.kids.add n

proc pick(t: Tree; i: int): Node {.noinline.} = t.kids[i]

proc pin(n: Node) {.noinline.} =
  GC_ref n
  GC_unref n

proc main =
  var t = Tree(kids: @[])
  for i in 0 ..< 3:
    let n = Node(value: i)
    keep t, n
  var sum = 0
  for i in 0 ..< t.kids.len:
    let k = t.kids[i]
    sum += k.value
  var other = Tree(kids: @[])
  for i in 0 ..< t.kids.len:
    other.kids.add t.kids[i]
  sum += pick(t, 1).value
  pin t.kids[0]
  echo sum, " ", other.kids.len

main()
