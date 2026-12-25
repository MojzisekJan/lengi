## Weak memory. A processor or the C compiler may let a thread see an old value of an atomic variable after another
## thread has stored a new one. So the last stores to each atomic variable are kept, and a load picks one of them.
##
## A load may not go back behind a store that its thread knows of, or behind one that a load it knows of has read. The
## operations with sequential consistency have rules of their own on top. The rules are those of C++20, a bit stricter
## where that is simpler, so an outcome that lengi shows is possible, but it does not show all of them. The order of
## the stores to one variable is the order in which they ran. A load never sees a store of the future.
##
## The approach is that of Miri and of Lidbury and Donaldson, "Dynamic Race Detection for C++11".

import std / tables
import values

type
  Clock* = seq[uint32]     ## by thread, missing entries are 0

  Store = object
    value: Scalar
    thread: int32          ## and `count`, its clock at the store
    count: uint32
    message: Clock         ## what an acquire load of this value learns
    readers: Clock         ## by thread its clock at the first load of this value, 0 for none
    seqCst: bool
    seenSeqCst: bool       ## by a load with sequential consistency

  Variable = ref object
    address: uint64
    width: int
    stores: seq[Store]     ## oldest first, the last one has the value in memory

  Stores* = object
    groups: Table[uint64, seq[Variable]]   ## by the address of the 8 bytes around them
    fences: Clock          ## what threads knew at their last sequentially consistent fence
    writes: Clock          ## by thread its clock at its last sequentially consistent store
    known: seq[Clock]      ## by thread: `writes` at its last such fence

  AtomicAccess* = object
    ## Who loads or stores, and what this thread knows.
    thread*: int
    clock*: Clock
    seqCst*: bool

const Kept = 16            ## stores per variable

proc join*(dest: var Clock; source: Clock) =
  while dest.len < source.len: dest.add 0'u32
  for i in 0 ..< source.len:
    if source[i] > dest[i]: dest[i] = source[i]

proc seen*(c: Clock; thread: int): uint32 {.inline.} =
  if thread < c.len: c[thread] else: 0'u32

proc put(c: var Clock; thread: int; count: uint32) =
  while c.len <= thread: c.add 0'u32
  c[thread] = count

proc initStores*(): Stores =
  Stores(groups: initTable[uint64, seq[Variable]](), fences: @[], writes: @[], known: @[newSeq[uint32](0)])

proc addThread*(s: var Stores) = s.known.add @[]

proc group(address: uint64): uint64 {.inline.} = address and not 7'u64

proc forgetAll*(s: var Stores) =
  ## Only one thread is left.
  s.groups = initTable[uint64, seq[Variable]]()
  s.fences = @[]
  s.writes = @[]
  for i in 0 ..< s.known.len: s.known[i] = @[]

proc forget*(s: var Stores; address: uint64) {.inline.} =
  ## The memory of these 8 bytes is gone.
  s.groups.del group(address)

proc find(s: Stores; address: uint64; width: int): nil Variable =
  result = nil
  for v in s.groups.getOrDefault(group(address), @[]):
    if v.address == address and v.width == width: return v

proc isKnown*(s: Stores; address: uint64; width: int): bool = find(s, address, width) != nil

proc begin*(s: var Stores; address: uint64; width: int; old: Scalar; message: Clock) =
  ## Before the first atomic store to a variable. Everybody knows the old value.
  let first = Store(value: old, thread: 0'i32, count: 0'u32, message: message, readers: @[], seqCst: false,
                    seenSeqCst: false)
  var vars = s.groups.getOrDefault(group(address), @[])
  vars.add Variable(address: address, width: width, stores: @[first])
  s.groups[group(address)] = vars

proc dropOverlaps(s: var Stores; address: uint64; width: int) =
  ## Variables that share bytes with this one lose their history.
  let vars = s.groups.getOrDefault(group(address), @[])
  if vars.len == 1: return
  var kept: seq[Variable] = @[]
  for v in vars:
    let same = v.address == address and v.width == width
    let apart = v.address + uint64(v.width) <= address or address + uint64(width) <= v.address
    if same or apart: kept.add v
  if kept.len < vars.len: s.groups[group(address)] = kept

proc add*(s: var Stores; address: uint64; width: int; value: Scalar; writer: AtomicAccess; message: Clock) =
  let v = find(s, address, width)
  if v == nil: return
  let count = seen(writer.clock, writer.thread)
  if v.stores.len == Kept: v.stores.delete 0
  v.stores.add Store(value: value, thread: int32(writer.thread), count: count, message: message, readers: @[],
                     seqCst: writer.seqCst, seenSeqCst: false)
  if writer.seqCst: put s.writes, writer.thread, count
  dropOverlaps s, address, width

proc endsSearch(s: Stores; x: Store; reader: AtomicAccess): bool =
  ## The load cannot see anything older than `x`.
  let writer = int(x.thread)
  if x.count <= seen(reader.clock, writer): return true
  for i in 0 ..< x.readers.len:
    if x.readers[i] > 0'u32 and x.readers[i] <= seen(reader.clock, i): return true
  if x.seqCst and (reader.seqCst or x.count <= seen(s.known[reader.thread], writer)): return true
  result = reader.seqCst and (x.seenSeqCst or x.count <= seen(s.fences, writer))

proc choices*(s: Stores; address: uint64; width: int; reader: AtomicAccess): int =
  ## How many stores the load can choose from, counted from the newest.
  let v = find(s, address, width)
  result = 1
  if v == nil: return
  while result < v.stores.len and not endsSearch(s, v.stores[v.stores.len - result], reader): inc result

proc load*(s: var Stores; address: uint64; width, back: int; reader: AtomicAccess; value: var Scalar;
           message: var Clock) =
  ## Reads the store `back` steps before the newest one. `value` and `message` are already those of the newest.
  let v = find(s, address, width)
  if v == nil: return
  let i = v.stores.len - 1 - back
  if back > 0: value = v.stores[i].value
  message = v.stores[i].message
  if seen(v.stores[i].readers, reader.thread) == 0'u32:
    put v.stores[i].readers, reader.thread, seen(reader.clock, reader.thread)
  if reader.seqCst: v.stores[i].seenSeqCst = true

proc seqCstFence*(s: var Stores; thread: int; clock: var Clock) =
  ## Such fences are ordered like updates of one global variable. As in Miri this also orders plain accesses, which
  ## can hide a data race but never invents one.
  join s.fences, clock
  join clock, s.fences
  join s.known[thread], s.writes
