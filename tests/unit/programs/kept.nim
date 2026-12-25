import std/syncio

{.feature: "assumeSync".}

type
  Node = ref object
    name: int
    next: nil Node
  Cache = object
    size: int
    last: nil Node

var cache = Cache(size: 0, last: nil)

proc remember(name: int) =
  cache.last = Node(name: name, next: cache.last)
  inc cache.size

proc main =
  for i in 1 .. 3: remember i
  let own = Node(name: 4, next: nil)
  echo own.name + cache.size

main()
