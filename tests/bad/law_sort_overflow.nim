# expect: broken-law 7
# lengi: --laws
import std / [syncio, algorithm]
type Event = object
  at: int32
  id: int
proc byTime(a, b: Event): int = int(a.at -% b.at)
proc main() =
  var s = @[Event(at: 2000000000'i32, id: 1), Event(at: -2000000000'i32, id: 2), Event(at: 0'i32, id: 3)]
  sort s, byTime
  for e in s: echo e.id
main()
