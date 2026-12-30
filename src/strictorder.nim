## The one order S of all operations with sequential consistency, as far as it is known. C++20 asks that such an order
## exists, and it need not be the one in which lengi ran them: a store with sequential consistency can become visible
## after a later relaxed store of the same thread.
##
## Two of them are in a known order when one happens before the other or when the values of their variable say so. A new
## operation must not close a circle. A fence with sequential consistency comes after all that ran before it, which is
## stricter than the rule and keeps this small: only the operations since the last fence can still be in any order.

import std / bitops

type
  Clock* = seq[uint32]     ## by thread, missing entries are 0

  Operation = object
    thread: int32
    count: uint32          ## of its thread
    earlier: uint64        ## the operations that come before it, one bit for each, with all that come before those
    address: uint64        ## of a load from a variable without a history, else 0
    width: int

  StrictSet* = object
    ## Some operations with sequential consistency.
    first*: int            ## the number of the earliest one, `NoStrict` without any
    window: int
    members: uint64        ## those of this window

  StrictOrder* = object
    count*: int            ## of all such operations and fences up to now
    window: int
    floor*: int            ## up to this number they come before all new ones
    fenced*: int           ## the same, but only because of a fence and not because there are so many operations
    operations: seq[Operation]

const
  NoStrict* = high(int)
  Window = 32

proc join*(dest: var Clock; source: Clock) =
  let n = source.len
  if n == 0: return
  if dest.len < n: dest.grow n, 0'u32
  # this runs at every atomic operation, so without a test of each index
  let d = cast[ptr UncheckedArray[uint32]](addr dest[0])
  let s = cast[ptr UncheckedArray[uint32]](addr source[0])
  for i in 0 ..< n:
    if s[i] > d[i]: d[i] = s[i]

proc seen*(c: Clock; thread: int): uint32 {.inline.} =
  if thread < c.len: c[thread] else: 0'u32

proc initStrictOrder*(): StrictOrder = StrictOrder(count: 0, window: 0, floor: 0, fenced: 0, operations: @[])

proc noStrict*(): StrictSet {.inline.} = StrictSet(first: NoStrict, window: 0, members: 0'u64)

proc close(o: var StrictOrder) =
  o.floor = o.count
  inc o.window
  o.operations.shrink 0

proc endWindow*(o: var StrictOrder) =
  ## From now on all operations up to now come before the new ones. For fences and variables whose history is lost.
  close o
  o.fenced = o.floor

proc strictFence*(o: var StrictOrder): int =
  ## The number of a new fence.
  inc o.count
  endWindow o
  result = o.count

proc makeRoom*(o: var StrictOrder) =
  ## Before the place of a new operation is chosen.
  if o.operations.len == Window: close o

proc membersNow*(o: StrictOrder; s: StrictSet): uint64 {.inline.} =
  if s.window == o.window: s.members else: 0'u64

proc knownBefore*(o: StrictOrder; clock: Clock): uint64 =
  ## The operations that have to come before one that knows `clock`.
  result = 0'u64
  for i in countdown(o.operations.len - 1, 0):
    let bit = 1'u64 shl uint64(i)
    if (result and bit) != 0'u64: continue
    let x = addr o.operations[i]
    if x.count <= seen(clock, int(x.thread)): result = result or x.earlier or bit

proc mustComeBefore*(o: StrictOrder; s: StrictSet; known: uint64): bool {.inline.} =
  ## One of `s` comes before every new operation for which `knownBefore` gives `known`.
  s.first <= o.fenced or (membersNow(o, s) and known) != 0'u64

proc isTooOld*(o: StrictOrder; s: StrictSet): bool {.inline.} = s.first <= o.floor
  ## One of `s` is said to come before all new operations, because nobody knows any more whether it has to.

proc unite*(o: StrictOrder; dest: var StrictSet; source: StrictSet) =
  dest.first = min(dest.first, source.first)
  dest.members = membersNow(o, dest) or membersNow(o, source)
  dest.window = o.window

proc add*(o: var StrictOrder; thread: int; clock: Clock; before, after: uint64): StrictSet =
  ## A new operation, which comes after those in `before` and before those in `after`, both from `membersNow`.
  inc o.count
  let own = 1'u64 shl uint64(o.operations.len)
  var earlier = knownBefore(o, clock)
  var direct = before and not earlier
  while direct != 0'u64:
    let i = 63 - leadingZeroBits(direct)
    earlier = earlier or o.operations[i].earlier or (1'u64 shl uint64(i))
    direct = direct and not earlier
  if after != 0'u64:
    for i in 0 ..< o.operations.len:
      if ((o.operations[i].earlier or (1'u64 shl uint64(i))) and after) != 0'u64:
        o.operations[i].earlier = o.operations[i].earlier or earlier or own
  o.operations.add Operation(thread: int32(thread), count: seen(clock, thread), earlier: earlier, address: 0'u64,
                             width: 0)
  result = StrictSet(first: o.count, window: o.window, members: own)

proc addLoad*(o: var StrictOrder; thread: int; clock: Clock; address: uint64; width: int) =
  ## A load of a variable without a history. It is in no order with other loads of the same value.
  discard add(o, thread, clock, 0'u64, 0'u64)
  let i = o.operations.len - 1
  o.operations[i].address = address
  o.operations[i].width = width

proc loadsOf*(o: StrictOrder; address: uint64; width: int): StrictSet =
  ## The loads that have read one of these bytes while there was no history. Those of older windows come first anyway.
  result = noStrict()
  for i in 0 ..< o.operations.len:
    let x = addr o.operations[i]
    if x.width == 0 or x.address + uint64(x.width) <= address or address + uint64(width) <= x.address: continue
    unite o, result, StrictSet(first: o.floor + 1 + i, window: o.window, members: 1'u64 shl uint64(i))
