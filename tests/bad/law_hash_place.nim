# expect: broken-law 9
# lengi: --laws
# the address of the parameter, not of the text
import std / [syncio, sets, hashes]
type Key = object
  parts: array[4, int]
  name: string
func `==`(a, b: Key): bool {.noinline.} = a.name == b.name
func hash(k: Key): Hash {.noinline.} = Hash(cast[uint](addr k)) shr 3
proc main() =
  var s = initHashSet[Key]()
  for i in 0 ..< 6: s.incl Key(parts: [i, i, i, i], name: "k" & $i)
  echo s.len
main()
