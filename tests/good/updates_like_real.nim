# lengi: --lost-updates
# More of them, closer to real programs.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

type
  Slot = object
    owner, uses, next: int
  Ring = object
    data: array[8, int]
    head, count: int

var
  gate, other: Lock
  notEmpty, notFull: Cond
  part = 0
  ring = Ring()
  sum = 0
  slots: array[4, Slot]
  firstFree = 0
  phase = 0
  arrived = 0
  epoch = 0
  current = 0
  tables: array[2, int]
  hits = 0
  cached = 0
  cachedAt = -1
  leader = -1
  term = 0

proc put(x: int) =
  acquire gate
  while ring.count == 8: wait notFull, gate
  ring.data[(ring.head + ring.count) and 7] = x
  inc ring.count
  signal notEmpty
  release gate

proc take(): int =
  acquire gate
  while ring.count == 0: wait notEmpty, gate
  result = ring.data[ring.head]
  ring.head = (ring.head + 1) and 7
  dec ring.count
  signal notFull
  release gate

proc pass(me, k: int) =               # a value goes through the ring and comes back changed
  if me == 0: put k
  else:
    let x = take()
    withLock other: sum = sum + x

proc relay(k: int) =                  # both take a value and put it back with one more
  put k
  let x = take()
  put x + 1
  discard take()

proc pool(k: int) =                   # a slot from a list of free ones, by number
  acquire gate
  let i = firstFree
  if i >= 0:
    firstFree = slots[i].next
  release gate
  if i < 0: return
  acquire gate
  let uses = slots[i].uses
  release gate
  acquire gate
  slots[i].uses = uses + 1            # it is ours, nobody else has written it
  release gate
  acquire gate
  slots[i].next = firstFree
  firstFree = i
  release gate

proc barrier() =
  acquire gate
  let mine = phase
  inc arrived
  if arrived == 2:
    arrived = 0
    phase = mine + 1
    broadcast notEmpty
  else:
    while phase == mine: wait notEmpty, gate
  release gate

proc flip(me, k: int) =               # one fills the table that is not in use, both wait for each other
  if me == 0:
    acquire gate
    let hidden = 1 - current
    release gate
    acquire gate
    tables[hidden] = k
    current = hidden
    release gate
  else:
    acquire gate
    sum = sum + tables[current]
    release gate
  barrier()

proc cache(k: int) =                  # an old result may win, both are right
  acquire gate
  let isNew = cachedAt == k
  var x = cached
  release gate
  if not isNew:
    x = k * k
    acquire gate
    cached = x
    cachedAt = k
    release gate

proc terms(me: int) =                 # the higher number wins
  acquire gate
  let mine = term + 1
  release gate
  acquire gate
  if mine > term:
    term = mine
    leader = me
  release gate

proc splitCount(k: int) =             # counts for itself and adds it up in one section
  var own = 0
  for i in 1..5: own = own + i
  acquire gate
  let before = hits
  hits = before + own
  release gate
  acquire gate
  if hits > before + own: sum = sum + 1
  release gate

proc work(arg: pointer) {.nimcall.} =
  let me = cast[int](arg)
  for k in 1..20:
    case part
    of 0: pass(me, k)
    of 1: relay(k)
    of 2: pool(k)
    of 3: barrier()
    of 4: flip(me, k)
    of 5: cache(k)
    of 6: terms(me)
    else: splitCount(k)

proc main() {.raises.} =
  initLock gate
  initLock other
  initCond notEmpty
  initCond notFull
  for i in 0 ..< 4: slots[i].next = if i < 3: i + 1 else: -1
  for i in 0..7:
    part = i
    var a, b: RawThread
    create a, work, cast[pointer](0)
    create b, work, cast[pointer](1)
    join a
    join b
  echo "in the ring: ", ring.count, ", arrived: ", arrived

try: main()
except: echo "no thread"
