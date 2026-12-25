# expect: leak 18
import std/syncio
type
  Node = ref object
    value: int
  Loop = object
    data: nil pointer

proc register(loop: var Loop; n: Node) =
  GC_ref n
  loop.data = cast[pointer](n)

proc unregister(loop: var Loop) =
  loop.data = nil      # without GC_unref

proc main =
  var loop = Loop(data: nil)
  let node = Node(value: 7)
  register loop, node
  echo node.value
  unregister loop

main()
