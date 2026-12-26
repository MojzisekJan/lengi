# Procs with the pragma noAlloc that keep to it: they use memory that exists, and may free. Other procs allocate before
# and after, also while a marked proc of another thread runs.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
template noAlloc() {.pragma.}

type Ring = object
  items: seq[int]
  next: int

proc put(r: var Ring; x: int) {.noAlloc, noinline.} =
  r.items[r.next mod r.items.len] = x
  inc r.next

proc release(p: ptr int): int {.noAlloc, noinline.} =
  result = p[]
  dealloc p

proc sum(s: seq[int]): int {.noAlloc, noinline.} =
  result = 0
  for x in s: result = result + x

proc last[T](s: seq[T]): T {.noAlloc, noinline.} = s[s.len - 1]

var ofWorker = 0

proc spin(arg: pointer) {.nimcall.} =
  var r = Ring(items: newSeq[int](4), next: 0)
  for i in 0 ..< 200: put r, i
  ofWorker = sum(r.items)

proc main =
  var r = Ring(items: newSeq[int](8), next: 0)
  for i in 0 ..< 20: put r, i
  var grown: seq[int] = @[]
  for i in 0 ..< 50: grown.add i
  let p = cast[ptr int](alloc(8))
  p[] = 5
  echo sum(r.items) + release(p) + sum(grown) + last(grown)

var worker: RawThread
try: create worker, spin, nil
except: quit 1
main()
join worker
echo ofWorker
