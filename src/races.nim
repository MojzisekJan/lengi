## Data races, found with vector clocks. Two accesses race when they touch the same bytes, come
## from different threads, one of them writes, one is not atomic, and nothing orders them.
##
## Each thread counts its releases. The clock of a thread says how far it has seen the others. A release writes the
## clock into the lock or atomic variable, an acquire takes it over from there. An earlier access is ordered
## before the running thread if its count is not above what this thread has seen.
##
## What an atomic load reads is decided in stores.nim.
##
## Nothing is recorded while there is only one thread. The end of a variable or heap block counts as a write to all of
## it, and so does the allocation of a heap block. Initial values that lengi sets do not count.

import std / [tables, syncio]
import values, memory, stores, lockorder

type
  Access* = object
    thread*: int32
    count: uint32          ## of its thread when it happened
    next: int32            ## in the list of its 8 bytes, or of the free ones; 0 is the end
    site*: Site
    mask: uint8            ## of the 8 bytes
    write*, atomic*: bool
    allocates*: bool       ## the write is the allocation of the block

  Birth = object
    ## Who allocated a heap block. The addresses of the owners of an id only rise, so `base` tells them apart.
    base: uint64
    thread: int32
    count: uint32          ## 0: not recorded
    site: Site

  Heads = unchecked ptr UncheckedArray[int32]

  Shadow = object
    ## Of one allocation: for every 8 bytes the list of accesses that later ones could race with.
    base, size: uint64
    heads: Heads           ## nil: nothing recorded
    synced: bool           ## there are atomic variables in it

  Races* = object
    active*: bool
    clocks: seq[Clock]     ## of the threads, empty after the join
    ends: seq[uint32]      ## the own number in the clock of a joined thread
    acquired: seq[Clock]   ## seen by relaxed loads, counts after an acquire fence
    fenced: seq[Clock]     ## at the last release fence
    released: Table[uint64, Clock]   ## by the address of the lock or atomic variable
    shadows: seq[Shadow]   ## by allocation
    births: seq[Birth]     ## by allocation
    stores: Stores         ## to the atomic variables
    order*: LockGraph
    pool: seq[Access]      ## entry 0 is not used
    free: int32
    unnamed*: seq[int32]   ## the entries of the last access that still need their place, see `name`

const
  Relaxed = 0
  Consume = 1
  Acquire = 2
  Release = 3
  AcqRel = 4
  SeqCst* = 5

proc cCalloc(n, size: int): Heads {.importc: "calloc", header: "<stdlib.h>".}
proc cFree(p: pointer) {.importc: "free", header: "<stdlib.h>".}

proc noAccess(): Access =
  Access(thread: 0'i32, count: 0'u32, next: 0'i32, site: NoSite, mask: 0'u8, write: false, atomic: false,
         allocates: false)

proc initRaces*(): Races =
  Races(active: false, clocks: @[@[1'u32]], ends: @[0'u32], acquired: @[newSeq[uint32](0)], fenced: @[newSeq[uint32](0)],
        released: initTable[uint64, Clock](), stores: initStores(), order: initLockGraph(),
        shadows: @[], births: @[], pool: @[noAccess()], free: 0'i32, unnamed: @[])

proc tick(r: var Races; me: int) =
  ## What the thread does from now on is not part of the release before.
  r.clocks[me][me] += 1'u32

proc release*(r: var Races; me: int; address: uint64; ofLock = false) =
  ## The unlock of something that several threads can release: the clocks add up. `ofLock`: which thread comes first
  ## there is luck, so it orders no requests for locks.
  if not r.active: return
  if not ofLock: release r.order, me, address
  var c = r.released.getOrDefault(address, newSeq[uint32](0))
  join c, r.clocks[me]
  r.released[address] = c
  tick r, me

proc acquire*(r: var Races; me: int; address: uint64; ofLock = false) =
  if r.active and not ofLock: acquire r.order, me, address
  if not r.active or not r.released.hasKey(address): return
  let c = r.released.getOrDefault(address, newSeq[uint32](0))
  join r.clocks[me], c

proc started*(r: var Races; parent, child: int) =
  ## `child` is the next number.
  r.active = true
  var c = r.clocks[parent]
  while c.len <= child: c.add 0'u32
  c[child] = 1'u32
  r.clocks.add c
  r.ends.add 0'u32
  r.acquired.add newSeq[uint32](0)
  r.fenced.add newSeq[uint32](0)
  addThread r.order, parent
  tick r, parent

proc clear*(r: var Races) =
  ## Forgets all accesses. Nothing else frees their lists, so this is also called at the end of a run.
  for i in 0 ..< r.shadows.len:
    if r.shadows[i].heads != nil: cFree(cast[pointer](r.shadows[i].heads))
  r.shadows = @[]
  r.births = @[]
  r.pool = @[noAccess()]
  r.free = 0'i32
  r.released = initTable[uint64, Clock]()
  forgetAll r.stores

proc joined*(r: var Races; me, other: int; alone: bool) =
  ## `alone`: no other thread is left. If this one has seen the end of all others, nothing can race any more.
  let c = r.clocks[other]
  join r.clocks[me], c
  r.ends[other] = c[other]
  r.clocks[other] = @[]        # each clock is as long as the number of threads before it
  r.acquired[other] = @[]
  r.fenced[other] = @[]
  joined r.order, me, other, alone
  if not alone: return
  for i in 0 ..< r.clocks.len:
    if i != me and max(r.ends[i], (if r.clocks[i].len > 0: r.clocks[i][i] else: 0'u32)) > seen(r.clocks[me], i): return
  r.active = false
  clear r

proc isAcquire(order: int): bool {.inline.} = order in Consume .. Acquire or order in AcqRel .. SeqCst
proc isRelease(order: int): bool {.inline.} = order in Release .. SeqCst

proc learn(r: var Races; me, order: int; message: Clock) =
  if isAcquire(order): join r.clocks[me], message
  else: join r.acquired[me], message

proc user*(me, order: int; event = 0'i32; since = -1'i32; settled = 0'i32; failOrder = Relaxed;
           expected = unset(); weak = false): AtomicAccess =
  AtomicAccess(thread: me, seqCst: order == SeqCst, failSeqCst: failOrder == SeqCst,
               expected: expected, event: event, since: since, settled: settled, weak: weak)

proc places*(r: var Races; p: Pointer; width: int; who: AtomicAccess; use: AtomicUse): int =
  ## How many choices an atomic operation has, see stores.nim.
  findPlaces(r.stores, p.address, width, who, use, r.clocks[who.thread])

proc knowsNewest*(r: var Races; me: int; p: Pointer; width: int): bool =
  knowsNewest(r.stores, p.address, width, r.clocks[me])

proc isCut*(r: Races): bool {.inline.} = r.stores.isCut

proc place*(r: Races; choice: int): int {.inline.} = r.stores.places[choice]
  ## As steps back from the newest store.

proc hasPlace*(r: Races; back, choices: int): bool =
  result = false
  for i in 0 ..< choices: result = result or r.stores.places[i] == back

proc isTaken*(r: var Races; p: Pointer; width, back: int): bool = isTaken(r.stores, p.address, width, back)

proc mayFail*(r: Races; back: int): bool {.inline.} = mayFail(r.stores, back)

proc valueAt*(r: var Races; p: Pointer; width, back: int): Scalar = valueAt(r.stores, p.address, width, back)

proc messageOf(r: var Races; p: Pointer; width, back: int): Clock =
  messageAt(r.stores, p.address, width, back, r.released.getOrDefault(p.address, newSeq[uint32](0)))

proc spread(r: var Races) =
  ## An acquire of any part of the dropped variables still learns what was released with their last store.
  for i in 0 ..< r.stores.dropped.len:
    let d = r.stores.dropped[i]
    let c = r.released.getOrDefault(d.address, newSeq[uint32](0))
    for k in 1 ..< d.width:
      let part = d.address + uint64(k)
      if c.len > 0: r.released[part] = c
      else: r.released.del part
  r.stores.dropped.shrink 0

proc comesTo*(r: var Races; p: Pointer; width: int) =
  ## Before an atomic operation. What was released with stores to parts of its bytes, or with a wider one, counts as
  ## released here.
  dropOverlaps r.stores, p.address, width
  if r.stores.dropped.len == 0: return
  spread r
  var c = newSeq[uint32](0)
  for k in 0 ..< width: join c, r.released.getOrDefault(p.address + uint64(k), newSeq[uint32](0))
  if c.len > 0: r.released[p.address] = c

proc keepHistory*(r: var Races; p: Pointer; width: int; old: Scalar) =
  ## Before the first store to a variable.
  if isKnown(r.stores, p.address, width): return
  begin r.stores, p.address, width, old, r.released.getOrDefault(p.address, newSeq[uint32](0))

proc hasHistory(r: var Races; p: Pointer) {.inline.} =
  ## A later plain write ends it.
  if int(p.prov) < r.shadows.len: r.shadows[int(p.prov)].synced = true

proc atomicLoad*(r: var Races; me: int; p: Pointer; width, order, back: int; event: int32) =
  noteLoad r.stores, p.address, width, back, user(me, order, event), r.clocks[me]
  let known = if isAcquire(order): joinMessage(r.stores, p.address, width, back, r.clocks[me])
              else: joinMessage(r.stores, p.address, width, back, r.acquired[me])
  if not known: learn r, me, order, r.released.getOrDefault(p.address, newSeq[uint32](0))
  acquire r.order, me, p.address

proc atomicWrite*(r: var Races; me: int; p: Pointer; width, order, back: int; value: Scalar;
                  update: bool; event: int32) =
  ## The store comes `back` steps before the newest one. `update`: it has also read the value there, and then the
  ## clocks of earlier releases stay.
  hasHistory r, p
  var c = newSeq[uint32](0)
  if update:
    c = messageOf(r, p, width, back)
    learn r, me, order, c
    acquire r.order, me, p.address
  release r.order, me, p.address
  if isRelease(order): join c, r.clocks[me]
  else: join c, r.fenced[me]
  add r.stores, p.address, width, value, back, user(me, order, event), r.clocks[me], c, update
  if back == 0 and (c.len > 0 or r.released.hasKey(p.address)): r.released[p.address] = ensureMove(c)
  if isRelease(order): tick r, me

proc fence*(r: var Races; me, order: int; event = 0'i32) =
  if isAcquire(order):
    let c = r.acquired[me]
    join r.clocks[me], c
  if order == SeqCst: strictFence r.stores, me, r.clocks[me], event
  if isRelease(order):
    let c = r.clocks[me]
    r.fenced[me] = c
    tick r, me

proc futexFence*(r: var Races; me: int) =
  ## The kernel orders futex calls like this.
  if not r.active: return
  kernelFence r.stores, r.clocks[me]
  fence r, me, SeqCst

proc drop(r: var Races; node: int32) =
  r.pool[int(node)].next = r.free
  r.free = node

proc newNode(r: var Races; a: Access): int32 =
  if r.free != 0'i32:
    result = r.free
    r.free = r.pool[int(result)].next
    r.pool[int(result)] = a
  else:
    result = int32(r.pool.len)
    r.pool.add a

proc forget(r: var Races; id: int) =
  ## The allocation is gone.
  let heads = r.shadows[id].heads
  if heads == nil: return
  let base = r.shadows[id].base
  for i in 0 ..< int((r.shadows[id].size + 7'u64) shr 3):
    var n = heads[i]
    if n != 0'i32 and r.shadows[id].synced:
      for k in 0 ..< 8: r.released.del base + uint64(8 * i + k)
      forget r.stores, base + uint64(8 * i)
      forget r.order, base + uint64(8 * i)
    while n != 0'i32:
      let next = r.pool[int(n)].next
      drop r, n
      n = next
  cFree(cast[pointer](heads))
  r.shadows[id] = Shadow(base: 0'u64, size: 0'u64, heads: nil, synced: false)

proc shadowOf(r: var Races; m: Memory; id: AllocId; address: uint64): int =
  ## -1 when there is no memory behind the pointer.
  result = int(id)
  if result <= 0: return -1
  while r.shadows.len <= result: r.shadows.add Shadow(base: 0'u64, size: 0'u64, heads: nil, synced: false)
  if r.shadows[result].heads != nil:
    if address - r.shadows[result].base < r.shadows[result].size: return
    forget r, result       # the id has a new owner
  var base, size = 0'u64
  bounds(m, id, base, size)
  if size == 0'u64: return -1
  let heads = cCalloc(int((size + 7'u64) shr 3), 4)
  if heads == nil: outOfMemory()
  r.shadows[result] = Shadow(base: base, size: size, heads: heads, synced: false)

proc covers(a, b: Access): bool {.inline.} =
  ## Whatever races with `b` also races with `a`, as far as the kind of access decides it.
  (a.write or not b.write) and (b.atomic or not a.atomic)

proc note(r: var Races; slot: unchecked ptr int32; now: Access; mask: uint8; other: var Access): bool =
  ## One access to the bytes `mask` of one group of 8 bytes. True when it races with `other`. Forgets the accesses that
  ## need not be kept: whatever races with them later also races with this one.
  let me = int(now.thread)
  var prev = 0'i32
  var n = slot[]
  while n != 0'i32:
    let a = r.pool[int(n)]
    let next = a.next
    let common = a.mask and mask
    var remainingMask = a.mask
    if common != 0'u8:
      let ordered = a.thread == now.thread or a.count <= seen(r.clocks[me], int(a.thread))
      if not ordered and (a.write or now.write) and not (a.atomic and now.atomic):
        other = a
        return true
      if a.thread == now.thread and a.count == now.count and common == mask and covers(a, now):
        return false       # nothing new
      if ordered and covers(now, a): remainingMask = a.mask and not mask
    if remainingMask == 0'u8:
      if prev == 0'i32: slot[] = next
      else: r.pool[int(prev)].next = next
      drop r, n
    else:
      if remainingMask != a.mask: r.pool[int(n)].mask = remainingMask
      prev = n
    n = next
  slot[] = newNode(r, Access(thread: now.thread, count: now.count, next: slot[], site: NoSite, mask: mask,
                             write: now.write, atomic: now.atomic, allocates: false))
  r.unnamed.add slot[]
  result = false

proc name*(r: var Races; site: Site) =
  ## Where the last access was. Most accesses are nothing new, then nobody has to search for their place.
  for n in r.unnamed: r.pool[int(n)].site = site
  r.unnamed.shrink 0

proc allocated*(r: var Races; me: int; p: Pointer; site: Site) =
  ## A new heap block.
  let id = int(p.prov)
  if not r.active or id <= 0: return
  while r.births.len <= id: r.births.add Birth(base: 0'u64, thread: 0'i32, count: 0'u32, site: NoSite)
  r.births[id] = Birth(base: p.address, thread: int32(me), count: r.clocks[me][me], site: site)

proc racesWithBirth(r: Races; me, id: int; base: uint64; other: var Access): bool =
  ## A later access cannot hide the allocation, so one comparison is enough.
  if id >= r.births.len or r.births[id].base != base: return false
  let b = r.births[id]
  result = int(b.thread) != me and b.count > seen(r.clocks[me], int(b.thread))
  if result:
    other = Access(thread: b.thread, count: b.count, next: 0'i32, site: b.site, mask: 0xff'u8, write: true,
                   atomic: false, allocates: true)

proc access*(r: var Races; m: Memory; me: int; p: Pointer; size: int; write, atomic: bool;
             other: var Access): bool =
  ## Records a legal access. True when it races with `other`. `name` has to follow if `unnamed` is not empty.
  result = false
  if size <= 0: return
  let id = shadowOf(r, m, p.prov, p.address)
  if id < 0: return
  if racesWithBirth(r, me, id, r.shadows[id].base, other): return true
  if write and not atomic and r.shadows[id].synced:
    overwritten r.stores, p.address, size
    if r.stores.dropped.len > 0: spread r
  let first = int(p.address - r.shadows[id].base)
  let last = min(first + size, int(r.shadows[id].size)) - 1
  let heads = r.shadows[id].heads
  let now = Access(thread: int32(me), count: r.clocks[me][me], next: 0'i32, site: NoSite, mask: 0'u8, write: write,
                   atomic: atomic, allocates: false)
  for i in first shr 3 .. last shr 3:
    let lo = max(first - 8 * i, 0)
    let hi = min(last - 8 * i, 7)
    let mask = uint8(((0xff'u32 shr uint32(7 - hi)) shr uint32(lo)) shl uint32(lo))
    if note(r, addr heads[i], now, mask, other): return true

proc released*(r: var Races; me: int; p: Pointer; other: var Access): bool =
  ## The end of an allocation counts as a write to all of it.
  result = false
  let id = int(p.prov)
  if id <= 0: return
  if racesWithBirth(r, me, id, p.address, other): return true
  if id >= r.shadows.len or r.shadows[id].heads == nil: return
  if p.address == r.shadows[id].base:
    let heads = r.shadows[id].heads
    for i in 0 ..< int((r.shadows[id].size + 7'u64) shr 3):
      var n = heads[i]
      while n != 0'i32:
        let a = r.pool[int(n)]
        if int(a.thread) != me and a.count > seen(r.clocks[me], int(a.thread)):
          other = a
          return true
        n = a.next
  forget r, id
