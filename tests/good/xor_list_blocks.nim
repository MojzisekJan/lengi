# An exclusive or list whose nodes are separate heap blocks.
import std/syncio

type Node = object
  value: int
  link: uint

proc main =
  var nodes: array[4, uint] = [0'u, 0'u, 0'u, 0'u]
  for i in 0..3: nodes[i] = cast[uint](alloc(sizeof(Node)))
  for i in 0..3:
    let before = if i > 0: nodes[i-1] else: 0'u
    let after = if i < 3: nodes[i+1] else: 0'u
    cast[ptr Node](nodes[i])[] = Node(value: i + 1, link: before xor after)
  var before = 0'u
  var here = nodes[0]
  while here != 0'u:
    let n = cast[ptr Node](here)
    echo n.value
    let next = n.link xor before
    before = here
    here = next
  for i in 0..3: dealloc(cast[pointer](nodes[i]))
main()
