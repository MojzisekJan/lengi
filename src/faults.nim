## Makes calls of the program fail on purpose, so that the code for a full memory or a broken file runs too.
## `--fail-alloc:N` lets allocation N return nil, `--fail-call:N` lets call N of a file or socket function fail.
## `--fail-allocs` and `--fail-calls` do that for one call after the other, each in a run of its own.
##
## The first of these runs fails nothing and counts. A place is a call stack. The run notes the first and the last
## call of each place in memory that it shares with the process that plans the runs, and only these calls are made to
## fail: a loop that allocates a million times is two runs.

import std / algorithm
import platform

const
  Slots = 1 shl 16         ## a power of two
  Depth* = 24              ## frames of a call stack that tell places apart

type
  FaultKind* = enum
    FailAlloc, FailCall

  Counter* = object
    seen*: int             ## calls so far
    failAt*: int           ## the call that fails, 0: none
    andLater*: bool        ## all calls after it fail too
    failed*: int           ## how many failed
    site*: int32           ## the `Site` of the first one that failed
    what*: int32           ## the C function of that call

  PlaceSlot = object
    key: uint64            ## 0: free
    first, last: int64     ## the numbers of its calls
    kind: int64

  Shared = object
    seen: array[2, int64]      ## by kind
    unnoted: int64             ## calls of places that had no room
    steps: int64               ## of the run
    slots: array[Slots, PlaceSlot]

  Faults* = object
    on*: bool              ## calls are counted
    armed*: bool           ## the next allocation is one of the program and not one that lengi makes for a C function
    key*: uint64           ## the place of the next call
    fromStart*: seq[int8]  ## by `Site`: 0 not known, 1 in the standard library, 2 in the program
    allocs*, calls*: Counter
    shared: unchecked ptr Shared    ## nil unless the places are noted

  Trial* = object
    ## One run.
    kind*: FaultKind
    at*: int
    andLater*: bool

  Plan* = object
    trials*: seq[Trial]
    seen*: array[2, int]       ## calls of the run that counted, by kind
    places*: array[2, int]
    unnoted*: int
    steps*: int64

proc hostMmap(address: nil pointer; size: uint; prot, flags, fd: int32; offset: int): nil pointer {.
  importc: "mmap", header: "<sys/mman.h>".}

proc sharedMemory*(size: int): nil pointer =
  ## Zeros that the processes made later share, or nil.
  const
    ReadWrite = 3'i32
    SharedPages = int32(MapAnonymous or 1)
  result = hostMmap(nil, uint(size), ReadWrite, SharedPages, -1'i32, 0)
  if cast[int](result) == -1: result = nil

proc noCounter(): Counter = Counter(seen: 0, failAt: 0, andLater: false, failed: 0, site: 0'i32, what: 0'i32)

proc noFaults*(): Faults =
  Faults(on: false, armed: false, key: 0'u64, fromStart: @[], allocs: noCounter(), calls: noCounter(), shared: nil)

proc sharePlaces*(f: var Faults): bool =
  ## Before the runs. False if there is no memory for it.
  let p = sharedMemory(sizeof(Shared))
  result = p != nil
  if result: f.shared = cast[unchecked ptr Shared](p)

proc forget*(f: var Faults) =
  ## For a run that fails a call: it notes no places, the plan must stay.
  f.shared = nil

proc mix*(h: var uint64; x: uint64) {.inline.} =
  h = (h xor x) * 0x100000001b3'u64
  h = h xor (h shr 29'u64)

proc notePlace(f: var Faults; kind: FaultKind; number: int) =
  let s = f.shared
  var key = f.key
  mix key, uint64(ord(kind)) + 1'u64
  if key == 0'u64: key = 1'u64
  var i = int(key and uint64(Slots - 1))
  for tries in 0 ..< 64:
    if s.slots[i].key == key:
      s.slots[i].last = int64(number)
      return
    if s.slots[i].key == 0'u64:
      s.slots[i] = PlaceSlot(key: key, first: int64(number), last: int64(number), kind: int64(ord(kind)))
      return
    i = (i + 1) and (Slots - 1)
  s.unnoted = s.unnoted + 1'i64

proc count(c: var Counter): bool =
  inc c.seen
  result = c.failAt > 0 and (c.seen == c.failAt or (c.andLater and c.seen > c.failAt))
  if result: inc c.failed

proc fails*(f: var Faults; kind: FaultKind): bool {.noinline.} =
  ## Counts a call of the program and says whether it has to fail.
  if not f.on: return false
  result = if kind == FailAlloc: count(f.allocs) else: count(f.calls)
  if f.shared == nil: return
  let number = if kind == FailAlloc: f.allocs.seen else: f.calls.seen
  f.shared.seen[ord(kind)] = int64(number)
  notePlace f, kind, number

proc noteSteps*(f: Faults; steps: int64) =
  if f.shared != nil: f.shared.steps = steps

proc plan*(f: Faults; kinds: set[FaultKind]; limit: int): Plan =
  ## After the run that counted: the first call of every place, then the last ones, as far as `limit` allows. A search
  ## that is cut short has then tried every place it could.
  const KindBit = 1 shl 60
  result = Plan(trials: @[], seen: [0, 0], places: [0, 0], unnoted: 0, steps: 0'i64)
  let s = f.shared
  if s == nil: return
  result.seen = [int(s.seen[0]), int(s.seen[1])]
  result.unnoted = int(s.unnoted)
  result.steps = s.steps
  var firsts: seq[int] = @[]
  var lasts: seq[int] = @[]
  for i in 0 ..< Slots:
    if s.slots[i].key == 0'u64: continue
    let kind = FaultKind(int(s.slots[i].kind))
    inc result.places[ord(kind)]
    if kind notin kinds: continue
    firsts.add ord(kind) * KindBit + int(s.slots[i].first)
    if s.slots[i].last != s.slots[i].first: lasts.add ord(kind) * KindBit + int(s.slots[i].last)
  sort firsts
  sort lasts
  var chosen: seq[int] = @[]
  for list in [firsts, lasts]:
    for x in list:
      if chosen.len < limit: chosen.add x
  for x in chosen: result.trials.add Trial(kind: FaultKind(x div KindBit), at: x mod KindBit, andLater: false)

proc clearPlaces*(f: Faults) =
  let s = f.shared
  if s == nil: return
  s.seen = [0'i64, 0'i64]
  s.unnoted = 0'i64
  s.steps = 0'i64
  for i in 0 ..< Slots: s.slots[i].key = 0'u64
