# expect: broken-law 9
# lengi: --laws
import std / [syncio, tables, hashes]
type
  NodeObj = object
    name: string
  Node = ref NodeObj
func `==`(a, b: Node): bool {.noinline.} = a.name == b.name
func hash(n: Node): Hash {.noinline.} = hash(cast[int](n))
proc main() =
  var t = initTable[Node, int]()
  for i in 0 ..< 6: t[Node(name: "n" & $i)] = i
  echo t.getOrDefault(Node(name: "n3"), -1)
main()
