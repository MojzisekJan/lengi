# lengi: --exclusive
import std / syncio

# A proc may change the location of its `var` parameter through a pointer that it has read there.

type
  Link = object
    next, prev: nil pointer
  List = object
    head: Link            # the first and the last node point back to it
    count: int
  Node = object
    link: Link            # at the start, so a pointer to it is one to the node
    list: nil ptr List
  Reader = object
    text: array[8, int]
    at: nil ptr int       # into `text`

proc link(p: nil pointer): ptr Link {.inline.} = cast[ptr Link](p)

proc init(list: var List) {.noinline.} =
  list.head.next = addr list.head
  list.head.prev = addr list.head
  list.count = 0

proc append(list: var List; n: ptr Node) {.noinline.} =
  let last = link(list.head.prev)
  n.link.prev = last
  n.link.next = addr list.head
  last.next = addr n.link
  list.head.prev = addr n.link
  inc list.count
  if list.head.next == list.head.prev: echo "one node"

proc length(list: var List): int {.noinline.} =
  result = 0
  var at = list.head.next
  while at != addr list.head:
    inc result
    at = link(at).next

proc unlink(n: ptr Node) {.noinline.} =
  # knows the list only by the pointers in the node
  let next = link(n.link.next)
  let prev = link(n.link.prev)
  prev.next = n.link.next
  next.prev = n.link.prev
  let list = n.list
  if list != nil: dec list.count

proc removeFirst(list: var List) {.noinline.} =
  let before = list.count
  unlink cast[ptr Node](list.head.next)
  if list.count != before - 1: echo "not counted"
  list.count = list.count + 0

proc put(r: var Reader; x: int) {.noinline.} =
  let at = r.at
  if at != nil:
    at[] = x
    r.at = cast[ptr int](cast[uint](at) + 8'u)
  r.text[7] = r.text[0] + r.text[1]

proc main() =
  var list = List(head: Link(next: nil, prev: nil), count: 0)
  init list
  var nodes = default(array[3, Node])
  for i in 0 .. 2:
    nodes[i].list = addr list
    append list, addr nodes[i]
  echo length(list)
  removeFirst list
  removeFirst list
  echo length(list), " ", list.count

  var r = Reader(text: default(array[8, int]), at: nil)
  r.at = addr r.text[0]
  put r, 5
  put r, 6
  echo r.text[7]

main()
