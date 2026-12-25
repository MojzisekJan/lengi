# expect: leak 12
# Two references are overwritten as bytes, the third one is released.
import std/syncio
type
  Node = ref object
    value: int
  Pair = object
    a, b: nil Node

proc main =
  var pair = Pair(a: nil, b: nil)
  let node = Node(value: 7)
  pair.a = node
  pair.b = node
  zeroMem addr pair, sizeof(Pair)
  echo node.value

main()
