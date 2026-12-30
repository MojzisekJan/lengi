## Weak memory. A processor or the C compiler may let a thread see an old value of an atomic variable after another
## thread has stored a new one, and two threads may see that their stores to two variables came in another order than
## the one in which they ran. So the last stores to each atomic variable are kept in their modification order. A load
## picks one of them, and a new store picks its place among them.
##
## An operation comes before all stores behind its place in the modification order, and before their loads. It must not
## come before something
##
## - that its thread knows of, by the vector clocks of races.nim,
## - that is before it in the order of all operations with sequential consistency, see strictorder.nim. A fence with
##   sequential consistency extends this rule to what its thread did before it and does after it.
##
## Nothing can come between an update, such as an exchange, and the store whose value it has read.
##
## The rules are those of C++20 without values out of thin air, a bit stricter where that is simpler. So an outcome that
## lengi shows is possible, but it does not show all of them: a load never sees a store of the future. The function
## `places` has all choices. The first one is the newest value, which is also the one in memory.

import std / tables
import values, arithmetic, strictorder
export strictorder.Clock, strictorder.join, strictorder.seen

type
  AtomicUse* = enum
    Loading, Storing, Updating, Swapping    ## Swapping: a compare-exchange, which only loads if it fails

  Store = object
    value: Scalar
    thread: int32          ## and `count`, its clock at the store
    count: uint32
    message: Clock         ## what an acquire load of this value learns
    readers: Clock         ## by thread its clock at the first load of this value, 0 for none
    update: bool           ## it has read the value of the store before it
    strict: StrictSet      ## the store and the loads of its value, those with sequential consistency
    own: StrictSet         ## without the loads
    event: int32           ## for --all-orders, when it ran

  Variable = ref object
    address: uint64
    width: int
    stores: seq[Store]     ## in modification order, the last one has the value in memory
    dropped: StrictSet     ## what `strict` was for the stores that are no longer kept
    next: nil Variable     ## in the same 8 bytes

  Fence = object
    ## With sequential consistency.
    number: int            ## in the order of `StrictOrder`
    thread: int32
    count: uint32
    before: Clock          ## what is known at the earlier ones

  Dropped* = object
    address*: uint64
    width*: int

  Stores* = object
    groups: Table[uint64, nil Variable]   ## the first one by the address of the 8 bytes around it
    last: nil Variable     ## the one that was used last
    strict: StrictOrder
    fences: seq[Fence]     ## the last ones
    oldFence: Fence        ## the newest one that is no longer in `fences`. Everybody is said to know it
    atFences: Clock        ## what is known at any of the fences
    inKernel: Clock        ## what is known at any call of the kernel for a futex
    strictEvent: int32     ## the event of the last operation with sequential consistency
    places*: seq[int]      ## the choices of the running operation, as steps back from the newest store
    isCut*: bool           ## a choice was left out, because too many operations with sequential consistency came since
    dropped*: seq[Dropped] ## variables without a history that later operations may still read in parts
    lastFailure: int       ## the last of them where a weak compare-exchange may fail without a reason

  AtomicAccess* = object
    ## Who loads or stores, and how. The clock of the thread comes with it.
    thread*: int
    seqCst*: bool
    failSeqCst*: bool      ## the order of a compare-exchange that fails
    expected*: Scalar      ## by it
    weak*: bool            ## it may fail without a reason
    event*: int32          ## for --all-orders: the number of this event
    since*: int32          ## and of the first one after the thread came to this operation, -1 for all choices
    settled*: int32        ## with sequential consistency the stores of earlier events count as seen

const
  Kept* = 16               ## stores per variable that an operation can choose from. Older ones are dropped now and then
  KeptFences = 32

proc put(c: var Clock; thread: int; count: uint32) =
  if c.len <= thread: c.grow thread + 1, 0'u32
  c[thread] = count

proc noFence(): Fence = Fence(number: 0, thread: -1'i32, count: 0'u32, before: @[])

proc initStores*(): Stores =
  Stores(groups: initTable[uint64, nil Variable](), last: nil, strict: initStrictOrder(), fences: @[],
         oldFence: noFence(),
         atFences: @[], inKernel: @[], strictEvent: -1'i32, places: @[0], isCut: false, dropped: @[], lastFailure: 0)

proc group(address: uint64): uint64 {.inline.} = address and not 7'u64

proc dropRange(s: var Stores; at, first, behind: uint64; width: int) =
  ## The variables of the group `at` with bytes from `first` up to `behind`. An atomic operation has a `width`, and the
  ## variable that it uses stays. The others go to `s.dropped` if a part of them still has the value of an atomic store.
  var v = s.groups.getOrDefault(at, nil)
  var before: nil Variable = nil
  while v != nil:
    let next = v.next
    let last = v.address + uint64(v.width)
    if last <= first or behind <= v.address or v.address == first and v.width == width: before = v
    else:
      if width > 0 or v.address < first or behind < last: s.dropped.add Dropped(address: v.address, width: v.width)
      s.last = nil
      if before != nil: before.next = next
      elif next != nil: s.groups[at] = next
      else: s.groups.del at
    v = next

proc forgetAll*(s: var Stores) =
  ## Only one thread is left.
  s = initStores()

proc overwritten*(s: var Stores; address: uint64; size: int) =
  ## A plain write: no later load can see an older value of these bytes. The variables beside them keep their history.
  let behind = address + uint64(size)
  var at = group(address)
  while at < behind:
    dropRange s, at, address, behind, 0
    at += 8'u64

proc forget*(s: var Stores; address: uint64) {.inline.} =
  ## The memory of these 8 bytes is gone.
  s.last = nil
  s.groups.del group(address)

proc find(s: Stores; address: uint64; width: int): nil Variable =
  result = s.groups.getOrDefault(group(address), nil)
  while result != nil and (result.address != address or result.width != width): result = result.next

proc lookUp(s: var Stores; address: uint64; width: int): nil Variable =
  ## One operation asks several times.
  result = s.last
  if result != nil and result.address == address and result.width == width: return
  result = find(s, address, width)
  if result != nil: s.last = result

proc isKnown*(s: var Stores; address: uint64; width: int): bool = lookUp(s, address, width) != nil

proc begin*(s: var Stores; address: uint64; width: int; old: Scalar; message: Clock) =
  ## Before the first atomic store to a variable. Everybody knows the old value. Of the loads up to now only those with
  ## sequential consistency matter, because they come before this store.
  let first = Store(value: old, thread: 0'i32, count: 0'u32, message: message, readers: @[], update: false,
                    strict: loadsOf(s.strict, address, width), own: noStrict(), event: -1'i32)
  let added = Variable(address: address, width: width, stores: @[first], dropped: noStrict(), next: nil)
  var v = s.groups.getOrDefault(group(address), nil)
  if v == nil: s.groups[group(address)] = added
  while v != nil:
    let next = v.next
    if next == nil: v.next = added
    v = next

proc dropOverlaps*(s: var Stores; address: uint64; width: int) =
  ## Before each atomic operation, also a load: variables of another width that share bytes with this one lose their
  ## history. So no two variables in `groups` share bytes.
  let last = s.last
  if last != nil and last.address == address and last.width == width: return
  dropRange s, group(address), address, address + uint64(width), width
  if s.dropped.len > 0: endWindow s.strict

# --- which places an operation can have

proc isKnownAt(x: Store; clock: Clock): bool =
  ## The store or one of its loads happened before the point with this clock.
  if x.count <= seen(clock, int(x.thread)): return true
  result = false
  for i in 0 ..< x.readers.len:
    if x.readers[i] > 0'u32 and x.readers[i] <= seen(clock, i): return true

proc knowsNewest*(s: var Stores; address: uint64; width: int; clock: Clock): bool =
  ## Then the operation has only one place.
  let v = lookUp(s, address, width)
  result = v == nil or v.stores.len == 1 or isKnownAt(v.stores[v.stores.len - 1], clock)

proc lastFence(s: Stores; clock: Clock): int =
  ## The newest one that a thread with this clock knows of, as an index. -1 for `oldFence`.
  result = s.fences.len - 1
  while result >= 0 and s.fences[result].count > seen(clock, int(s.fences[result].thread)): dec result

proc firstKept(v: Variable): int {.inline.} = max(v.stores.len - Kept, 0)

proc oldest(s: var Stores; v: Variable; clock: Clock; seqCst: bool): int =
  ## The first store after which the operation can have its place.
  result = v.stores.len - 1
  let first = firstKept(v)
  if result == first or isKnownAt(v.stores[result], clock): return
  let known = if seqCst: knownBefore(s.strict, clock) else: 0'u64
  let at = lastFence(s, clock)
  while result > first:
    let x = addr v.stores[result]
    if isKnownAt(x[], clock): return
    if seqCst:
      if isKnownAt(x[], s.atFences) or mustComeBefore(s.strict, x.strict, known): return
      if isTooOld(s.strict, x.strict):
        s.isCut = true
        return
    elif at >= 0:
      if x.strict.first < s.fences[at].number or isKnownAt(x[], s.fences[at].before): return
    elif s.oldFence.number > 0:
      if x.strict.first < s.oldFence.number or isKnownAt(x[], s.oldFence.before):
        s.isCut = true     # the thread may not know this fence
        return
    dec result

proc hasOwnOrder(s: Stores; v: Variable; i: int; who: AtomicAccess; use: AtomicUse; seqCst: bool): bool =
  ## For --all-orders: no order of the threads gives this choice with the newest value, because something ran between
  ## a store behind the place and this operation that has to be between them.
  if who.since < 0'i32: return true
  result = false
  for k in i + 1 ..< v.stores.len:
    let event = v.stores[k].event
    if event < who.since or use != Storing and v.stores[i].event > event or
        seqCst and s.strictEvent > event: return true

proc findPlaces*(s: var Stores; address: uint64; width: int; who: AtomicAccess; use: AtomicUse;
                 clock: Clock): int =
  ## Puts the choices into `s.places` and returns their number.
  result = 1
  s.places.shrink 1        # it always begins with 0
  s.lastFailure = 0
  if who.seqCst or who.failSeqCst: makeRoom s.strict
  let v = lookUp(s, address, width)
  if v == nil or v.stores.len == 1: return
  let last = v.stores.len - 1
  let first = oldest(s, v, clock, who.seqCst)
  let firstFailed = if use == Swapping and who.failSeqCst != who.seqCst: oldest(s, v, clock, who.failSeqCst) else: first
  var settled = false       # a store behind the place is that old
  for i in countdown(last - 1, min(first, firstFailed)):
    settled = settled or v.stores[i+1].event < who.settled
    if i >= firstFailed and not (who.failSeqCst and settled): s.lastFailure = last - i
    var kind = use
    if use == Swapping:
      let same = canonical(v.stores[i].value.bits, -width) == canonical(who.expected.bits, -width)
      kind = if same and not (who.weak and v.stores[i+1].update): Updating else: Loading
    let isFailed = use == Swapping and kind == Loading
    if i < (if isFailed: firstFailed else: first): continue
    if kind != Loading and v.stores[i+1].update: continue
    let seqCst = if isFailed: who.failSeqCst else: who.seqCst
    if seqCst and settled: continue
    if hasOwnOrder(s, v, i, who, kind, seqCst): s.places.add last - i
  result = s.places.len

proc isTaken*(s: var Stores; address: uint64; width, back: int): bool =
  ## Another update follows at once, so a weak compare-exchange in this place can only fail.
  let v = lookUp(s, address, width)
  result = v != nil and back > 0 and v.stores[v.stores.len - back].update

proc mayFail*(s: Stores; back: int): bool {.inline.} = back <= s.lastFailure
  ## A weak compare-exchange that fails without a reason is a load with another memory order, which has fewer places.

proc valueAt*(s: var Stores; address: uint64; width, back: int): Scalar =
  let v = lookUp(s, address, width)
  result = if v == nil: unset() else: v.stores[v.stores.len - 1 - back].value

proc messageAt*(s: var Stores; address: uint64; width, back: int; default: Clock): Clock =
  let v = lookUp(s, address, width)
  result = if v == nil: default else: v.stores[v.stores.len - 1 - back].message

proc joinMessage*(s: var Stores; address: uint64; width, back: int; dest: var Clock): bool =
  ## False when the variable has no history.
  let v = lookUp(s, address, width)
  if v == nil: return false
  join dest, v.stores[v.stores.len - 1 - back].message
  result = true

# --- the operations

proc noteStrict(s: var Stores; v: Variable; who: AtomicAccess; clock: Clock; at: int; isLoad: bool): StrictSet =
  ## For an operation with sequential consistency that has loaded the store `at` or comes just behind it.
  makeRoom s.strict        # an operation with several places has done it before the choice
  var before = 0'u64
  var after = 0'u64
  for i in at + 1 ..< v.stores.len: after = after or membersNow(s.strict, v.stores[i].strict)
  var i = at
  while i >= 0:
    let x = addr v.stores[i]
    # two loads of the same value are in no order
    before = before or membersNow(s.strict, if i == at and isLoad: x.own else: x.strict)
    if membersNow(s.strict, x.own) != 0'u64: break      # all that is before it is known to be
    dec i
  if i < 0: before = before or membersNow(s.strict, v.dropped)
  s.strictEvent = who.event
  result = add(s.strict, who.thread, clock, before, after)

proc noteLoad*(s: var Stores; address: uint64; width, back: int; who: AtomicAccess; clock: Clock) =
  let v = lookUp(s, address, width)
  if v == nil:
    if who.seqCst:
      makeRoom s.strict
      s.strictEvent = who.event
      addLoad s.strict, who.thread, clock, address, width
    return
  let i = v.stores.len - 1 - back
  if seen(v.stores[i].readers, who.thread) == 0'u32:
    put v.stores[i].readers, who.thread, seen(clock, who.thread)
  if who.seqCst:
    let own = noteStrict(s, v, who, clock, i, true)
    unite s.strict, v.stores[i].strict, own

proc add*(s: var Stores; address: uint64; width: int; value: Scalar; back: int; who: AtomicAccess;
          clock, message: Clock; update: bool) =
  ## Puts a new store `back` steps before the newest one, 0 makes it the newest.
  let v = lookUp(s, address, width)
  if v == nil: return
  let at = v.stores.len - back        # its index
  let strict = if who.seqCst: noteStrict(s, v, who, clock, at - 1, false) else: noStrict()
  v.stores.add Store(value: value, thread: int32(who.thread), count: seen(clock, who.thread),
                        message: message, readers: @[], update: update, strict: strict, own: strict, event: who.event)
  for i in countdown(v.stores.len - 1, at + 1): swap v.stores[i], v.stores[i-1]
  if v.stores.len == 2 * Kept:
    for i in 0 ..< Kept:
      unite s.strict, v.dropped, v.stores[i].strict
      swap v.stores[i], v.stores[i+Kept]
    v.stores.shrink Kept

proc strictFence*(s: var Stores; thread: int; clock: Clock; event: int32) =
  ## A fence with sequential consistency.
  let number = strictFence(s.strict)
  s.strictEvent = event
  if s.fences.len == KeptFences:
    s.oldFence = s.fences[0]
    s.fences.delete 0
  s.fences.add Fence(number: number, thread: int32(thread), count: seen(clock, thread), before: s.atFences)
  join s.atFences, clock

proc kernelFence*(s: var Stores; clock: var Clock) =
  ## The kernel has one lock for all calls with the same futex, and programs rely on it. This also orders plain
  ## accesses, which can hide a data race but never invents one.
  join s.inKernel, clock
  join clock, s.inKernel
