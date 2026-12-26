# expect: broken-law 9
# lengi: --laws
# the pairs (1, 2) and (2, 1) are equal
import std / [syncio, tables, sets, hashes]
type Edge[T] = object
  a, b: T
func `==`[T: Keyable](x, y: Edge[T]): bool {.noinline.} =
  (x.a == y.a and x.b == y.b) or (x.a == y.b and x.b == y.a)
func hash[T: Keyable](e: Edge[T]): Hash {.noinline.} = !$(Hash(0) !& hash(e.a) !& hash(e.b))
proc main() =
  var s = initHashSet[Edge[int]]()
  for (a, b) in [(1, 2), (2, 3), (2, 1)]: s.incl Edge[int](a: a, b: b)
  echo s.len
main()
