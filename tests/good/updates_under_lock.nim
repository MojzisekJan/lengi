# lengi: --lost-updates
# Correct ways to read under a lock and write the same variable under it later.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

type
  Node = object
    next: nil ptr Node
    value: int
  State = enum
    Idle, Busy, Done

var
  gate: Lock
  changed: Cond
  part = 0
  total = 0
  best = 0
  version = 0
  state = Idle
  turn = 0
  jobs: array[64, int]
  jobCount = 40
  free: nil ptr Node = nil
  nodes: array[8, Node]
  slots: array[4, int]
  handled = 0

proc whole() =                     # one section
  withLock gate: total = total + 1

proc optimistic() =                # computes outside, looks again and repeats
  while true:
    acquire gate
    let old = total
    release gate
    let next = old * 3 + 1
    acquire gate
    if total == old:
      total = next
      release gate
      return
    release gate

proc versioned() =                 # the same with a number for the version
  while true:
    acquire gate
    let old = total
    let seen = version
    release gate
    let next = old + 7
    acquire gate
    if version == seen:
      total = next
      inc version
      release gate
      return
    release gate

proc maximum(k: int) =
  acquire gate
  let old = best
  release gate
  let mine = (k * 37) mod 101
  if mine > old:
    acquire gate
    if mine > best: best = mine
    release gate

proc once() =                      # the first one that comes does the work
  acquire gate
  let isMine = state == Idle
  if isMine: state = Busy
  release gate
  if isMine:
    acquire gate
    state = Done
    release gate

proc rounds(me: int) =             # the threads take turns
  acquire gate
  while turn != me: wait changed, gate
  let mine = turn
  release gate
  acquire gate
  turn = 1 - mine
  broadcast changed
  release gate

proc queue() =                     # takes a job, puts two smaller ones back
  acquire gate
  var job = 0
  if jobCount > 0:
    dec jobCount
    job = jobs[jobCount]
  release gate
  if job > 1:
    acquire gate
    if jobCount < 60:
      jobs[jobCount] = job div 2
      inc jobCount
    release gate

proc freeList() =                  # takes a node and gives it back
  acquire gate
  let node = free
  if node != nil: free = node.next
  release gate
  if node != nil:
    acquire gate
    node.next = free
    free = node
    release gate

proc borrow(k: int) =              # takes the number out of its place, 0 means that it is away
  let i = k and 3
  acquire gate
  let mine = slots[i]
  if mine != 0: slots[i] = 0
  release gate
  if mine != 0:
    acquire gate
    slots[i] = mine + 1
    release gate

proc setAnew(k: int) =             # the last one wins, whatever was there
  acquire gate
  let old = total
  release gate
  if old >= 0:
    acquire gate
    total = k
    release gate

proc progress(k: int) =            # tells how far it is, and only one thread writes
  acquire gate
  let seen = handled
  release gate
  if seen < k:
    acquire gate
    inc handled
    release gate

proc reserve() =                   # takes a range of numbers, uses it, and adds what it did elsewhere
  acquire gate
  let first = total
  total = first + 10
  release gate
  let sum = first * 10 + 45
  acquire gate
  best = best + sum
  release gate

proc get(i: int): int = jobs[i]

proc shift() =                     # moves all items one place on, the last one gets a new number
  acquire gate
  let first = get(0)
  release gate
  acquire gate
  for i in 0 ..< 5: jobs[i] = get(i + 1)
  jobs[5] = 7
  release gate
  if first < 0: best = 0

proc work(arg: pointer) {.nimcall.} =
  let me = cast[int](arg)
  for k in 1..20:
    case part
    of 0: whole()
    of 1: optimistic()
    of 2: versioned()
    of 3: maximum(k)
    of 4: once()
    of 5: rounds(me)
    of 6: queue()
    of 7: freeList()
    of 8: borrow(k)
    of 9: setAnew(k)
    of 10: progress(k)
    of 11: reserve()
    else: shift()

proc main() {.raises.} =
  initLock gate
  initCond changed
  for i in 0 ..< 40: jobs[i] = i
  for i in 0 ..< 8:
    nodes[i].next = free
    free = addr nodes[i]
  for i in 0 ..< 4: slots[i] = 1
  for i in 0..12:
    part = i
    var a, b: RawThread
    create a, work, cast[pointer](0)
    create b, work, cast[pointer](1)
    join a
    join b
  echo "handled: ", handled > 0, ", turn: ", turn

try: main()
except: echo "no thread"
