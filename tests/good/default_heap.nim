# lengi: --leaks
# allocator: default
# Every request of the default allocator is a block of its own, also in threads and with the counters for statistics.
import std / [syncio, rawthreads]
type
  Node = ref object
    next: nil Node
    value: int

proc work(p: pointer) {.nimcall.} =
  var s: seq[int] = @[]
  for i in 0 ..< 100: s.add i
  let text = $s.len & " items in a thread"
  if text != "100 items in a thread": quit 1

proc blocks =
  let p = alloc0(40)
  let q = realloc(p, 400)
  echo cast[ptr UncheckedArray[byte]](q)[39] == 0'u8, " ", allocatedSize(q) >= 400
  echo getOccupiedMem() >= 400, " ", getTotalMem() > 0, " ", getFreeMem() >= 0
  echo realloc(q, 0) == nil           # it is released

proc main {.raises.} =
  var t = default(RawThread)
  create(t, work, nil)
  join t
  let n = Node(value: 1, next: Node(value: 2, next: nil))
  let second = n.next
  if second != nil: echo second.value
  blocks()

try: main()
except: echo "no thread"
