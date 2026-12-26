# expect: broken-law 9
# lengi: --laws
import std / [syncio, algorithm]
type Row = ref object
  size: int
  name: string
proc main() =
  var s = @[Row(size: 2, name: "a"), Row(size: 1, name: "b"), Row(size: 2, name: "c")]
  sort s, proc (a, b: Row): int =
    if a.size < b.size: -1 else: 1
  for r in s: echo r.name
main()
