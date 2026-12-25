import std/syncio

type Node = ref object
  value: int

proc unregister(n: Node) =
  GC_unref n    # nobody called GC_ref

proc main =
  let a = Node(value: 7)
  let b = a
  unregister a
  echo b.value

main()
