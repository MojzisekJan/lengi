import std/syncio
# GC_unref frees `outer`, and its hook releases `inner`. That is no GC_unref for `inner`.
type Node = ref object
  value: int

proc main =
  let inner = Node(value: 5)
  var outer: ref Node
  new outer
  outer[] = inner
  GC_ref inner
  GC_unref outer
  zeroMem addr outer, sizeof(pointer)
  echo inner.value

main()
