# A list whose links are the exclusive or of both neighbours. The provenance of a link is mixed from two blocks.
import std/syncio

type Node = object
  value: int
  link: uint

proc main =
  # all nodes in one block, so that every link belongs to one allocation
  let nodes = cast[ptr UncheckedArray[Node]](alloc(5 * sizeof(Node)))
  let base = cast[uint](nodes)
  for i in 0..4:
    let before = if i > 0: uint((i - 1) * sizeof(Node)) else: 0'u
    let after = if i < 4: uint((i + 1) * sizeof(Node)) else: 0'u
    nodes[i] = Node(value: i + 1, link: before xor after)
  var before = 0'u
  var here = 0'u
  for i in 0..4:
    let n = cast[ptr Node](base + here)
    echo n.value
    let next = n.link xor before
    before = here
    here = next
  dealloc(nodes)

main()
