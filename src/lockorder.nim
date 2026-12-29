## Locks that threads take in different orders. One thread holds A and asks for B, another one holds B and asks for A:
## with bad luck both wait forever. The run that is checked does not have to hang for that.
##
## Every request while other locks are held is remembered. A new one is reported when it closes a circle of requests
## that could wait at the same time, so
##
## - each of them is by another thread,
## - no two of these threads held the same lock, which would keep them apart,
## - nothing orders two of them: neither the start and end of threads nor atomic variables and wake-ups. The locks
##   themselves do not count, which thread comes first there is luck.
##
## `tryAcquire` cannot wait, so it adds a held lock but no request. An order that comes from a variable the threads
## read under a lock is not seen. Requests of a program with one thread do not count, it has seen their end.

import std / [tables, sets]
import values, memory, stores

type
  HeldLock* = object
    lock*: Pointer
    site*: Site
    number*: int           ## how many locks were taken before

  Request* = object
    ## A thread waited for `wanted` while it held `held` and the other locks in `all`.
    thread*: int
    held*, wanted*: HeldLock
    all: seq[uint64]           ## and the read-write locks, `ReadOnly` higher if it holds them for reading
    clock: Clock

  Group = object
    ## The requests of threads that held the same lock, the oldest first.
    requests: seq[Request]
    wanted: Table[uint64, seq[int]]   ## where they are in `requests`, by the lock they wait for

  LockGraph* = object
    held: seq[seq[HeldLock]]   ## by thread, in the order they were taken
    groups: seq[Group]
    groupOf: Table[uint64, int]
    wanted: HashSet[uint64]    ## the locks of all requests
    clocks: seq[Clock]         ## of the threads, without the order that locks make
    released: Table[uint64, Clock]   ## by the address of an atomic variable
    takes: int
    locks: HashSet[uint64]     ## their addresses, which also are atomic variables of the library

const ReadOnly* = 1'u64

proc newGroup(): Group = Group(requests: @[], wanted: initTable[uint64, seq[int]]())

proc initLockGraph*(): LockGraph =
  LockGraph(held: @[newSeq[HeldLock](0)], groups: @[], groupOf: initTable[uint64, int](), wanted: initHashSet[uint64](),
            clocks: @[@[1'u32]], released: initTable[uint64, Clock](), takes: 0, locks: initHashSet[uint64]())

proc addThread*(o: var LockGraph; parent: int) =
  ## The new thread has the next number.
  let child = o.clocks.len
  var c = o.clocks[parent]
  while c.len <= child: c.add 0'u32
  c[child] = 1'u32
  o.clocks.add c
  o.clocks[parent][parent] += 1'u32
  o.held.add newSeq[HeldLock](0)

proc joined*(o: var LockGraph; me, other: int; alone: bool) =
  let c = o.clocks[other]
  join o.clocks[me], c
  o.clocks[other] = @[]        # each clock is as long as the number of threads before it
  if alone:
    o.groups = @[]
    o.groupOf = initTable[uint64, int]()
    o.wanted = initHashSet[uint64]()
    o.released = initTable[uint64, Clock]()

proc isPartOfLock(o: LockGraph; address: uint64): bool =
  ## The highest bit marks the wake-ups of a futex, see `wakeOf`.
  o.locks.contains(address and 0x7fff_ffff_ffff_ffff'u64)

proc release*(o: var LockGraph; me: int; address: uint64) =
  ## The running thread writes an atomic variable or wakes another one.
  if isPartOfLock(o, address): return
  var c = o.released.getOrDefault(address, newSeq[uint32](0))
  join c, o.clocks[me]
  o.released[address] = c
  o.clocks[me][me] += 1'u32

proc acquire*(o: var LockGraph; me: int; address: uint64) =
  if isPartOfLock(o, address) or not o.released.hasKey(address): return
  let c = o.released.getOrDefault(address, newSeq[uint32](0))
  join o.clocks[me], c

proc forget*(o: var LockGraph; address: uint64) =
  ## The 8 bytes there are gone, and no other variable gets their address.
  if o.released.len == 0: return
  for k in 0'u64 .. 7'u64: o.released.del address + k

proc orders(a, b: Request): bool =
  ## Whatever thread `a` did before its request, thread `b` had seen the request.
  a.clock[a.thread] <= seen(b.clock, a.thread)

proc canMeet(a, b: Request): bool =
  result = a.thread != b.thread and not orders(a, b) and not orders(b, a)
  if not result: return
  for lock in a.all:
    let whole = lock and not ReadOnly
    if b.all.find(whole) >= 0 or lock == whole and b.all.find(whole + ReadOnly) >= 0: return false

proc closes(o: LockGraph; path: var seq[Request]): bool =
  ## The last request waits for a lock. Is there a thread that holds it and waits for the next one, up to the lock that
  ## the first thread holds?
  let last = path[path.len-1]
  if last.wanted.lock.address == path[0].held.lock.address: return true
  result = false
  let at = o.groupOf.getOrDefault(last.wanted.lock.address, -1)
  if at < 0: return
  for i in 0 ..< o.groups[at].requests.len:
    var fits = true
    for p in path: fits = fits and canMeet(p, o.groups[at].requests[i])
    if fits:
      path.add o.groups[at].requests[i]
      if closes(o, path): return true
      discard path.pop()

proc sameRequest(a, b: Request): bool =
  a.thread == b.thread and a.held.lock.address == b.held.lock.address and
    a.wanted.lock.address == b.wanted.lock.address and a.all == b.all

proc add(g: var Group; r: Request) =
  ## Of equal ones the newest is enough.
  let lock = r.wanted.lock.address
  var places = g.wanted.getOrDefault(lock, newSeq[int](0))
  for i in places:
    if sameRequest(g.requests[i], r):
      g.requests[i] = r
      return
  places.add g.requests.len
  g.wanted[lock] = places
  g.requests.add r

proc remember(o: var LockGraph; r: Request) =
  let lock = r.held.lock.address
  var at = o.groupOf.getOrDefault(lock, -1)
  if at < 0:
    at = o.groups.len
    o.groups.add newGroup()
    o.groupOf[lock] = at
  add o.groups[at], r
  o.wanted.incl r.wanted.lock.address

proc isHeld*(o: LockGraph; me: int; address: uint64): bool =
  result = false
  for h in o.held[me]:
    if h.lock.address == address: return true

proc holdsAny*(o: LockGraph; me: int): bool {.inline.} = o.held[me].len > 0

proc request*(o: var LockGraph; me: int; lock: Pointer; site: Site; threaded: bool;
              guards: seq[uint64]): seq[Request] =
  ## Before the running thread waits for the lock. The result is the circle, empty if there is none. The first request
  ## is the new one.
  result = @[]
  let wanted = HeldLock(lock: lock, site: site, number: 0)
  if not threaded or isHeld(o, me, lock.address): return
  var all: seq[uint64] = @[]
  for h in o.held[me]: all.add h.lock.address
  for g in guards: all.add g
  for i in 0 ..< o.held[me].len:
    let r = Request(thread: me, held: o.held[me][i], wanted: wanted, all: all, clock: o.clocks[me])
    remember o, r
    var path = @[r]
    if closes(o, path): return path

proc take*(o: var LockGraph; me: int; lock: Pointer; site: Site) =
  o.locks.incl lock.address
  o.held[me].add HeldLock(lock: lock, site: site, number: o.takes)
  inc o.takes

proc drop(o: var LockGraph; thread: int; address: uint64): bool =
  ## A lock taken twice has two entries.
  result = false
  for i in countdown(o.held[thread].len - 1, 0):
    if o.held[thread][i].lock.address == address:
      o.held[thread].delete i
      return true

proc give*(o: var LockGraph; me: int; address: uint64): bool {.discardable.} =
  ## False if the thread does not hold the lock.
  drop(o, me, address)

proc giveOther*(o: var LockGraph; address: uint64; waiting: seq[int]): bool =
  ## A lock of the standard library may be released by another thread than the one that took it. The threads that still
  ## wait for a lock have an entry too, but they come last. False if no thread has one.
  result = false
  for thread in 0 ..< o.held.len:
    if waiting.find(thread) < 0 and drop(o, thread, address): return true
  for thread in waiting:
    if drop(o, thread, address): return true

proc locksOf*(o: LockGraph; thread: int): seq[HeldLock] = o.held[thread]

proc destroyed*(o: var LockGraph; address: uint64) =
  ## Another lock may get this address.
  let own = o.groupOf.getOrDefault(address, -1)
  if own >= 0: o.groups[own] = newGroup()
  if o.wanted.contains(address):
    o.wanted.excl address
    for i in 0 ..< o.groups.len:
      if not o.groups[i].wanted.hasKey(address): continue
      var left = newGroup()
      for r in o.groups[i].requests:
        if r.wanted.lock.address != address: add left, r
      o.groups[i] = left
  for thread in 0 ..< o.held.len:
    while drop(o, thread, address): discard
