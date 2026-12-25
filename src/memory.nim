## The simulated memory. Every global, constant and heap block, and every variable whose address is taken, is one
## allocation.
##
## A pointer is an address and the id of the allocation it may access. The id stays with it when it is copied, stored,
## or cast to an integer and back, so an access through it can be checked even if the address belongs to something
## else. Bytes that were not set may be copied. `loadScalar` clears `init` for them, and `eval.nim` reports their use.
##
## Contents are kept in cells of 8 bytes. A cell knows for each byte if it is initialised and if it is part of a
## pointer. All pointer bytes of a cell share one id. When a cell would need two ids (packed structs, a half
## overwritten pointer), its allocation switches to one id per byte.
##
## In a cell without pointer bytes the place of the id says where the bytes without a value began: minus the `Site` of
## that variable or heap block. A copy takes it along. 0 stands for the allocation that the cell is in, because the
## kernel gives the cells of a big block. When the bytes of one cell began in two places, none is named.
##
## Ids of released allocations are used again after a long time, so that a program that runs for hours does not fill
## the memory with dead variables. Addresses are never used again. That is how a very old pointer is recognised.
##
## A number computed from the addresses of two allocations gets the id `AnyAlloc`, for example the exclusive or of two
## links. An access through it goes to the allocation at its address, see `settled`. This accepts relative pointers,
## but a wrong address that hits another allocation is not found there.
##
## The history of a heap block or a variable, for `--track`, costs nothing without that option: the allocation is
## `frozen`, so that the fast ways do not store into it, and the slow ones leave a `BlockEvent` for `eval.nim`.
##
## `--costs` counts heap blocks by the place that allocated them. A block that was not read yet is `unread`: it is
## `frozen` and has the size 0, so that the fast ways do not reach it. The slow ones use the size in `AllocInfo`, and
## the first read puts it back. A copy and its original are `tracked` and `frozen` until one of them changes.
##
## There is a gap between two allocations. An address is a multiple of the alignment that the type needs. With an even
## seed it is never a multiple of twice that, with an odd seed always. An access at a fixed offset that needs more is
## aligned by chance in one of the two cases at most, so two seeds find it. A check against the alignment of the type
## alone would need one run, but it would report code that computes an aligned address in a byte array itself.

import std/syncio
import "values", addresses, copies

const
  PoolCells = 16
  PageCells = 4096

type
  AllocClass* = enum
    StackVar, Global, ConstData, HeapBlock, ProcAddr

  Site* = distinct int32
    ## A name and a source position, see `newSite`. A number is cheap to keep for each allocation.

  SiteInfo = object
    name: string
    pos: SrcPos
    callers: Callers

  Callers* = array[2, Site]    ## the innermost first, then `NoSite`

  Cell = object
    bits: uint64
    prov: AllocId      ## of the bytes in `provMask`. If that is 0: where the unset bytes began, see `originOf`
    init: uint8
    provMask: uint8

  Cells = unchecked ptr UncheckedArray[Cell]
  ByteIds = unchecked ptr UncheckedArray[AllocId]

  Alloc = object
    ## What an access needs, 32 bytes. The rest is in `AllocInfo`.
    base: uint64
    size: uint64       ## 0 after the release, so that no access fits
    cells: Cells
    class: AllocClass
    live, frozen: bool
    recycled: bool     ## the id had an earlier owner with a lower address
    perByte: bool      ## one id per byte, behind the cells; replaces `prov` and `provMask`
    tracked: bool      ## for `--track`, `frozen` too while it is not written. For `--costs`, see `copies.nim`
    unread: bool       ## a heap block that is hidden behind the size 0 until its first read, for `--costs`
    counted: bool      ## a heap block for the object of a `ref`, only set after `markRefs`

  AllocPtr = unchecked ptr Alloc

  AllocInfo = object
    size: uint64
    site, freedSite: Site
    next: AllocId      ## in its graveyard
    number: int32      ## of a heap block, see `heapBlocks`

  BigStore = object
    ## In front of the cells of a big store, as large as one of them. A list that lets go of what is left at the end.
    next, previous: BigPtr

  BigPtr = unchecked ptr BigStore

  Pool = object
    ## Owns all cells. A small store comes from a page and goes to the free ones of its size, where the first word is
    ## the address of the next. The first word of a page is the address of the page before.
    free: array[PoolCells + 1, Cells]
    page: Cells
    left: int          ## cells in `page` that were never used
    big: BigPtr

  Graveyard = object
    ## Released ids wait in a queue before they are used again.
    first, last: AllocId
    count, limit: int

  BlockEventKind* = enum
    NoEvent, Allocated, Freed, Stored, Written, Copied   ## of the tracked block or variable
    Made, FirstRead, Filled                              ## of any heap block, for `--costs`

  BlockEvent* = object
    ## The last thing that happened to an allocation.
    kind*: BlockEventKind
    old*, now*: uint64     ## Stored: its first word, where a `ref` has its reference count
    id*: AllocId           ## Made, FirstRead. Written and Copied: the bytes at `trackOffset` have changed
    value*: Scalar         ## Written
    source*: Pointer       ## Copied, nil for a parameter

  SiteCosts* = object
    ## Of all heap blocks from one place.
    blocks*, bytes*: int
    copied*: int           ## bytes, by `memcpy` and the like at this place
    unread*: int           ## blocks that were freed and never read
    needless*: int         ## copies that were not needed, see `copies.nim`
    kept*: int             ## blocks that were not freed
    lastKept*: int         ## the number of the last one
    unknown*: int          ## copies of a block that was not recognised

  Chains = object
    ## Finds the number of a site with callers. A hash table, its length is a power of two.
    keys: seq[uint64]    ## the numbers of the three sites, 0 for a free place
    sites: seq[Site]
    used: int

  Memory* = object
    sites: seq[SiteInfo]
    chains: Chains
    infos: seq[AllocInfo]
    pool: Pool
    allocs: seq[Alloc] ## index is the id; entry 0 is `NoAlloc` and never live
    nextAddr: uint64
    oddSeed: bool      ## see `placeFor`
    deadVars, deadBlocks: Graveyard
    byAddress: AddressIndex
    heapBlocks*: int       ## how many there were. This numbers them, an id can come back.
    notable: int           ## the number of the first block that `noteBlock` has to see
    track: int             ## the number of the tracked block, or 0
    trackOffset*: int      ## of the bytes whose writes are shown, or -1 for the history of the block
    trackedVars*: seq[Site]    ## the variables given to `track`
    trackedSizes*: seq[int]    ## of these variables, or of the heap block
    counting: bool         ## for `--costs`
    marksRefs*: bool       ## for `--leaks` and `--track`: blocks are marked as `counted`
    nextIsRef*: bool       ## the block that is allocated next is for the object of a `ref`
    costs: seq[SiteCosts]  ## by site, may be shorter than `sites`
    copies: Copies
    event*: BlockEvent

  Chunk = object
    ## Up to 8 bytes on their way from or to cells.
    bits: uint64
    prov: AllocId
    init, provMask: uint8
    mixed: bool        ## more than one id, `prov` is useless

  ByteProv = array[8, AllocId]

const
  FirstAddr = 0x10000'u64
  Gap = 16'u64
  DeadVars = 512             ## small, so that the entries stay in the CPU cache
  DeadBlocks = 1 shl 20
  StaleDistance = 0x2000'u64  ## less than DeadVars * Gap: closer than that is an index error, not an old pointer

func `==`*(a, b: Site): bool {.borrow.}

proc cCalloc(n, size: csize_t): Cells {.importc: "calloc", header: "<stdlib.h>".}
proc cMalloc(size: csize_t): Cells {.importc: "malloc", header: "<stdlib.h>".}
proc cFree(p: pointer) {.importc: "free", header: "<stdlib.h>".}

proc `=copy`(dest: var Pool; source: Pool) {.error.}

proc `=wasMoved`(p: var Pool) =
  p.page = nil
  p.big = nil

proc `=destroy`(p: Pool) =
  var page = p.page
  while page != nil:
    let previous = cast[Cells](page[0].bits)
    cFree cast[pointer](page)
    page = previous
  var big = p.big
  while big != nil:
    let next = big.next
    cFree cast[pointer](big)
    big = next

template NoSite*: Site = Site(0)

proc newGraveyard(limit: int): Graveyard =
  Graveyard(first: NoAlloc, last: NoAlloc, count: 0, limit: limit)

proc noEvent(): BlockEvent =
  BlockEvent(kind: NoEvent, old: 0'u64, now: 0'u64, id: NoAlloc, value: unset(), source: nilPointer())

proc initMemory*(seed = 0): Memory =
  ## The seed changes the addresses.
  result = Memory(sites: @[SiteInfo(name: "", pos: noPos(), callers: [NoSite, NoSite])],
                  chains: Chains(keys: newSeq[uint64](256), sites: newSeq[Site](256), used: 0),
                  infos: @[], pool: default(Pool), allocs: @[], nextAddr: FirstAddr, oddSeed: (seed and 1) != 0,
                  deadVars: newGraveyard(DeadVars), deadBlocks: newGraveyard(DeadBlocks),
                  byAddress: initAddressIndex(), heapBlocks: 0, notable: high(int), track: 0, trackOffset: -1,
                  trackedVars: @[], trackedSizes: @[], counting: false, marksRefs: false, nextIsRef: false,
                  costs: @[], copies: initCopies(),
                  event: noEvent())
  result.allocs.add Alloc(base: 0'u64, size: 0'u64, cells: nil, class: Global, live: false, frozen: false,
                          recycled: false, perByte: false, tracked: false, unread: false)
  result.infos.add AllocInfo(size: 0'u64, site: NoSite, freedSite: NoSite, next: NoAlloc, number: 0'i32)

proc newSite*(m: var Memory; name: string; pos: SrcPos): Site =
  ## For `allocate` and `release`. Make one for each place in the program, not for each allocation.
  result = Site(m.sites.len)
  m.sites.add SiteInfo(name: name, pos: pos, callers: [NoSite, NoSite])

proc find(c: Chains; key: uint64): int {.inline.} =
  ## The place of the key, or a free one.
  let mask = c.keys.len - 1
  result = int((key * 0x9E3779B97F4A7C15'u64) shr 32) and mask
  while c.keys[result] != 0'u64 and c.keys[result] != key: result = (result + 1) and mask

proc grow(c: var Chains) =
  let old = c
  c.keys = newSeq[uint64](2 * old.keys.len)
  c.sites = newSeq[Site](2 * old.keys.len)
  for i in 0 ..< old.keys.len:
    if old.keys[i] != 0'u64:
      let at = find(c, old.keys[i])
      c.keys[at] = old.keys[i]
      c.sites[at] = old.sites[i]

proc withCallers*(m: var Memory; site: Site; callers: Callers): Site =
  ## The site for blocks that were allocated or freed there by these calls. The same calls give the same site.
  const Limit = 1'i32 shl 21
  if callers[0] == NoSite or int32(site) >= Limit or int32(callers[0]) >= Limit or int32(callers[1]) >= Limit:
    return site
  let key = (uint64(int32(site)) shl 42) or (uint64(int32(callers[0])) shl 21) or uint64(int32(callers[1]))
  var at = find(m.chains, key)
  if m.chains.keys[at] == 0'u64:
    result = Site(m.sites.len)
    m.sites.add SiteInfo(name: "", pos: m.sites[int(site)].pos, callers: callers)
    if 2 * m.chains.used >= m.chains.keys.len:
      grow m.chains
      at = find(m.chains, key)
    m.chains.keys[at] = key
    m.chains.sites[at] = result
    inc m.chains.used
  else: result = m.chains.sites[at]

proc fail(kind: ErrorKind; id: AllocId; msg: string): Failure = failure(kind, msg, id)

proc title*(m: Memory; id: AllocId): string =
  ## "heap block x of 16 bytes"
  let i = int(id)
  if i <= 0 or i >= m.allocs.len: return "no allocation"
  case m.allocs[i].class
  of StackVar: result = "variable"
  of Global: result = "global"
  of ConstData: result = "constant"
  of HeapBlock: result = "heap block"
  of ProcAddr: result = "proc"
  let name = m.sites[int(m.infos[i].site)].name
  if name.len > 0:
    result.add " "
    result.add name
  if m.allocs[i].class != ProcAddr:
    result.add " of "
    result.add plural(int(m.infos[i].size), "byte")

proc isStale(a: Alloc; address: uint64): bool =
  ## The pointer belongs to an earlier owner of the id.
  a.recycled and address < a.base and a.base - address > StaleDistance

proc staleMsg(what: string): string =
  what & " a variable or heap block that was released long ago"

proc known(m: Memory; id: AllocId): bool {.inline.} =
  int(id) > 0 and int(id) < m.allocs.len

proc accessError(m: Memory; p: Pointer; size, align: int; write: bool): Failure {.noinline.} =
  ## Checks in this order: nil, no allocation, freed, bounds, alignment, writing a constant.
  let what = $size & "-byte" & (if write: " write" else: " read")
  if p.address == 0'u64: return fail(NullAccess, NoAlloc, what & " through a nil pointer")
  if size == 0: return ok()
  if not known(m, p.prov):
    let msg = what & " at address " & $p.address
    if p.address < 4096'u64: return fail(NullAccess, NoAlloc, msg & ", probably a field or element of nil")
    return fail(InvalidPointer, NoAlloc, msg & ", which is not a pointer to anything")
  let id = int(p.prov)
  if isStale(m.allocs[id], p.address): return fail(UseAfterFree, NoAlloc, staleMsg(what & " of"))
  let name = title(m, p.prov)
  if not m.allocs[id].live: return fail(UseAfterFree, p.prov, what & " of released " & name)
  if m.allocs[id].class == ProcAddr: return fail(InvalidPointer, p.prov, what & " of the code of " & name)
  let off = p.address - m.allocs[id].base
  let blockSize = m.allocs[id].size
  if size < 0 or off > blockSize or uint64(size) > blockSize - off:
    return fail(OutOfBounds, p.prov, what & " at offset " & $cast[int64](off) & " of " & name)
  if align > 1 and (p.address and uint64(align - 1)) != 0'u64:
    return fail(Misaligned, p.prov, what & " at offset " & $off & " of " & name & " needs alignment " & $align)
  if write and m.allocs[id].frozen: return fail(WriteToConst, p.prov, what & " to read-only " & name)
  result = ok()

proc fits(a: Alloc; p: Pointer; size, align: int): bool {.inline.} =
  ## The checks for a read of at least one byte. The size of a proc and of a released allocation is 0.
  let off = p.address - a.base
  size > 0 and off <= a.size and uint64(size) <= a.size - off and
    (align <= 1 or (p.address and uint64(align - 1)) == 0'u64)

proc entry(m: var Memory; id: AllocId): AllocPtr {.inline.} =
  ## Valid until the next `allocate`. An unknown id gives entry 0, which is never live.
  let i = int(id)
  if i >= 0 and i < m.allocs.len: addr m.allocs[i]
  else: addr m.allocs[0]

proc settled*(m: var Memory; p: Pointer): Pointer =
  ## The same address with the allocation it is in now, for a pointer with `AnyAlloc`. Builds the index of the
  ## addresses if there is none, or if `add` dropped it.
  result = p
  if p.prov != AnyAlloc: return
  if not m.byAddress.active:
    m.byAddress.start
    for i in 1 ..< m.allocs.len: m.byAddress.add m.allocs[i].base, m.infos[i].size, AllocId(i)
    m.byAddress.finish
  result.prov = m.byAddress.find(p.address)

proc cellCount(size: uint64): int {.inline.} = int((size shr 3) + uint64((size and 7'u64) != 0'u64))

proc takeCells(p: var Pool; n: int): Cells =
  if p.free[n] != nil:
    result = p.free[n]
    p.free[n] = cast[Cells](result[0].bits)
    return
  if p.left < n:
    let page = cMalloc(csize_t(PageCells * sizeof(Cell)))
    if page == nil: return nil
    page[0].bits = cast[uint64](p.page)
    p.page = page
    p.left = PageCells - 1
  result = cast[Cells](addr p.page[PageCells - p.left])
  p.left -= n

proc newBig(p: var Pool; n, cellSize: int): Cells =
  ## All zero. The kernel gives zero pages, so an untouched part of a big store costs nothing.
  let store = cast[BigPtr](cCalloc(csize_t(n + 1), csize_t(cellSize)))   # calloc finds an overflow
  if store == nil: return nil
  store.next = p.big
  if p.big != nil: p.big.previous = store
  p.big = store
  result = cast[Cells](cast[uint](store) + uint(sizeof(BigStore)))

proc dropBig(p: var Pool; cells: Cells) =
  let store = cast[BigPtr](cast[uint](cells) - uint(sizeof(BigStore)))
  if store.next != nil: store.next.previous = store.previous
  if store.previous != nil: store.previous.next = store.next
  else: p.big = store.next
  cFree cast[pointer](store)

func asOrigin(site: Site): AllocId {.inline.} = AllocId(-int32(site))

proc newCells(p: var Pool; size: uint64; site: Site): Cells =
  let n = cellCount(size)
  if n <= PoolCells:
    result = takeCells(p, n)
    if result != nil:
      for i in 0 ..< n: result[i] = Cell(bits: 0'u64, prov: asOrigin(site), init: 0'u8, provMask: 0'u8)
  else: result = newBig(p, n, sizeof(Cell))

proc dropCells(p: var Pool; cells: Cells; n: int; perByte: bool) =
  if n == 0: return
  if n <= PoolCells and not perByte:
    cells[0].bits = cast[uint64](p.free[n])
    p.free[n] = cells
  else: dropBig p, cells

proc takeId(infos: seq[AllocInfo]; g: var Graveyard): AllocId {.inline.} =
  if g.count <= g.limit: return NoAlloc
  result = g.first
  g.first = infos[int(result)].next
  dec g.count

proc bury(infos: var seq[AllocInfo]; g: var Graveyard; id: AllocId) {.inline.} =
  if g.count == 0: g.first = id
  else: infos[int(g.last)].next = id
  g.last = id
  inc g.count

proc placeFor(free, align: uint64; oddSeed: bool): uint64 {.inline.} =
  ## A multiple of `align`, and of twice that only if the seed is odd.
  result = (free + Gap + align - 1'u64) and not (align - 1'u64)
  if ((result and align) == 0'u64) != oddSeed: result += align

proc isTracked(a: Alloc): bool {.inline.} = a.frozen and a.tracked

proc trackBlock*(m: var Memory; number, offset: int) =
  ## `number` is 0 if only variables are tracked.
  m.track = number
  m.trackOffset = offset
  if number > 0: m.notable = number

proc countCosts*(m: var Memory) =
  m.counting = true
  m.notable = 1

proc markRefs*(m: var Memory) =
  m.marksRefs = true
  m.notable = 1

proc costsAt(m: var Memory; site: Site): var SiteCosts =
  while m.costs.len <= int(site): m.costs.add SiteCosts(blocks: 0, bytes: 0, copied: 0, unread: 0, needless: 0, unknown: 0, kept: 0, lastKept: 0)
  result = m.costs[int(site)]

proc hide*(m: var Memory; id: AllocId) =
  ## The block counts as never read.
  let e = entry(m, id)
  if e.live:
    e.unread = true
    e.frozen = true
    e.size = 0'u64

proc wake(m: var Memory; id: AllocId): bool {.noinline.} =
  ## The first read of a block. False if it was read before.
  let e = entry(m, id)
  result = e.unread
  if result:
    e.unread = false
    e.frozen = e.tracked
    e.size = m.infos[int(id)].size

proc noteBlock(m: var Memory; id: AllocId) {.noinline.} =
  m.allocs[int(id)].counted = m.nextIsRef
  if m.counting:
    let info = m.infos[int(id)]
    inc costsAt(m, info.site).blocks
    costsAt(m, info.site).bytes += int(info.size)
    m.event.kind = Made
    m.event.id = id
    hide m, id
  elif m.heapBlocks == m.track:
    m.allocs[int(id)].frozen = true
    m.allocs[int(id)].tracked = true
    m.trackedSizes = @[int(m.allocs[int(id)].size)]
    if m.trackOffset < 0: m.event.kind = Allocated

proc chargeTo*(m: var Memory; id: AllocId; site: Site) =
  ## Another place pays for the new block.
  let info = addr m.infos[int(id)]
  if onSameLine(m, site, info.site): return
  dec costsAt(m, info.site).blocks
  costsAt(m, info.site).bytes -= int(info.size)
  info.site = site
  inc costsAt(m, site).blocks
  costsAt(m, site).bytes += int(info.size)

proc unwatch(m: var Memory; id: AllocId) =
  let e = entry(m, id)
  e.tracked = false
  e.frozen = e.unread

proc noteChanged*(m: var Memory; id: AllocId) {.noinline.} =
  ## For `--costs`: the copies of the block were needed.
  if not m.counting or not isInvolved(m.copies, id): return
  var sites: seq[int32] = @[]
  forget m.copies, id, sites
  unwatch m, id

proc fillsCopy(m: var Memory; id: AllocId; offset, size: int) {.noinline.} =
  ## A store into a block that was not read yet.
  var isFirst = false
  if not entry(m, id).tracked: return
  if fills(m.copies, id, offset, size, isFirst):
    if isFirst:
      m.event.kind = Filled
      m.event.id = id
  else: noteChanged m, id

proc startAlike*(m: Memory; a, b: AllocId): bool =
  ## The first 8 bytes are the same, also in a block that counts as never read.
  let x = addr m.allocs[int(a)].cells[0]
  let y = addr m.allocs[int(b)].cells[0]
  result = x.bits == y.bits and x.init == y.init

proc setSource*(m: var Memory; id, source: AllocId) =
  ## The original of a copy, `NoAlloc` if it is not known.
  if source == NoAlloc:
    inc costsAt(m, m.infos[int(id)].site).unknown
    return
  setSource m.copies, id, source
  let e = entry(m, source)
  e.tracked = true
  e.frozen = true

proc noteFreed(m: var Memory; id: AllocId) {.noinline.} =
  ## Of the tracked block, or of one that was never read.
  let e = entry(m, id)
  if m.counting and e.tracked:
    var sites: seq[int32] = @[]
    forget m.copies, id, sites
    for site in sites: inc costsAt(m, Site(site)).needless
    e.tracked = false
  if e.unread:
    e.unread = false
    inc costsAt(m, m.infos[int(id)].site).unread
  elif not m.counting and m.trackOffset < 0: m.event.kind = Freed

proc addCopied(m: var Memory; site: Site; dest: Pointer; size: int) {.noinline.} =
  if entry(m, dest.prov).class == HeapBlock: costsAt(m, site).copied += size

proc countCopy*(m: var Memory; site: Site; dest: Pointer; size: int) {.inline.} =
  ## Bytes that were copied into a heap block.
  if m.counting: addCopied m, site, dest, size

proc countContents*(m: var Memory; id: AllocId) =
  ## The new block gets a copy of the contents of another one.
  costsAt(m, m.infos[int(id)].site).copied += int(m.infos[int(id)].size)
  begin m.copies, id, int32(m.infos[int(id)].site)
  entry(m, id).tracked = true

proc countBlock(m: var Memory; id: AllocId) {.inline.} =
  inc m.heapBlocks
  m.infos[int(id)].number = int32(m.heapBlocks)
  if m.heapBlocks >= m.notable: noteBlock m, id

proc allocate*(m: var Memory; size: int; align: int; class: AllocClass; site: Site): Pointer =
  ## The nil pointer when `size` is negative or the host has not enough memory.
  result = nilPointer()
  if size < 0: return
  let realSize = if class == ProcAddr: 0'u64 else: uint64(size)
  var cells: Cells = nil
  if realSize > 0'u64:
    cells = newCells(m.pool, realSize, site)
    if cells == nil: return
  let base = placeFor(m.nextAddr, uint64(max(align, 1)), m.oddSeed)
  m.nextAddr = base + realSize
  var id = NoAlloc
  if class == HeapBlock: id = takeId(m.infos, m.deadBlocks)
  elif class == StackVar: id = takeId(m.infos, m.deadVars)
  if id == NoAlloc:
    id = AllocId(m.allocs.len)
    m.allocs.add Alloc(base: base, size: realSize, cells: cells, class: class, live: true, frozen: false,
                       recycled: false, perByte: false, tracked: false, unread: false)
    m.infos.add AllocInfo(size: realSize, site: site, freedSite: NoSite, next: NoAlloc, number: 0'i32)
  else:
    let e = entry(m, id)
    e.base = base
    e.size = realSize
    e.cells = cells
    e.live = true
    e.frozen = false
    e.recycled = true
    e.perByte = false
    e.tracked = false
    let info = addr m.infos[int(id)]
    info.size = realSize
    info.site = site
  if class == HeapBlock: countBlock m, id
  if m.byAddress.active: m.byAddress.add base, realSize, id
  result = Pointer(address: base, prov: id)

proc blockError(m: Memory; p: Pointer; class: AllocClass; what: string; freed: ErrorKind): Failure =
  ## `p` must be the start of a live allocation of that class.
  if p.address == 0'u64: return fail(InvalidFree, NoAlloc, what & " of nil")
  if not known(m, p.prov):
    return fail(InvalidFree, NoAlloc, what & " of address " & $p.address & ", which is not a pointer to anything")
  let id = int(p.prov)
  if isStale(m.allocs[id], p.address): return fail(freed, NoAlloc, staleMsg(what & " of"))
  let name = title(m, p.prov)
  if m.allocs[id].class != class:
    return fail(InvalidFree, p.prov, what & " of " & name & ", which is not a " & (
      if class == HeapBlock: "heap block" else: "variable of this kind"))
  if not m.allocs[id].live: return fail(freed, p.prov, what & " of released " & name)
  if p.address != m.allocs[id].base:
    let off = cast[int64](p.address - m.allocs[id].base)
    return fail(InvalidFree, p.prov, what & " of a pointer to offset " & $off & " of " & name)
  result = ok()

proc release*(m: var Memory; p: Pointer; class: AllocClass; site: Site): Failure =
  ## The end of a variable or a heap free. `free(NULL)` is legal in C, the caller must filter it.
  let e = entry(m, p.prov)
  if not e.live or e.base != p.address or e.class != class:
    if p.prov == AnyAlloc: return release(m, settled(m, p), class, site)
    return blockError(m, p, class, "release", DoubleFree)
  dropCells m.pool, e.cells, cellCount(m.infos[int(p.prov)].size), e.perByte
  e.cells = nil
  e.size = 0'u64
  e.live = false
  m.infos[int(p.prov)].freedSite = site
  if class == HeapBlock:
    if e.frozen: noteFreed m, p.prov
    bury(m.infos, m.deadBlocks, p.prov)
  elif class == StackVar: bury(m.infos, m.deadVars, p.prov)
  result = ok()

proc blockSize*(m: var Memory; p: Pointer; dest: var int; class = HeapBlock): Failure =
  ## The requested size of a heap block, for realloc and allocatedSize. `p` must be its start.
  let q = settled(m, p)
  result = blockError(m, q, class, "size query", UseAfterFree)
  if not result.failed: dest = int(m.infos[int(q.prov)].size)

proc bounds*(m: Memory; id: AllocId; base, size: var uint64) =
  ## Of a live allocation, size 0 for any other.
  let known = int(id) > 0 and int(id) < m.allocs.len
  base = if known: m.allocs[int(id)].base else: 0'u64
  size = if known and m.allocs[int(id)].live: m.infos[int(id)].size else: 0'u64

proc heapInUse*(m: Memory): int =
  ## Bytes in live heap blocks.
  result = 0
  for i in 1 ..< m.allocs.len:
    if m.allocs[i].live and m.allocs[i].class == HeapBlock: result += int(m.infos[i].size)

proc costs*(m: var Memory): seq[(SrcPos, SiteCosts)] =
  ## Of every place that allocated or copied. Call it at the end of the program.
  for i in 1 ..< m.allocs.len:
    if m.allocs[i].live and m.allocs[i].class == HeapBlock:
      let number = int(m.infos[i].number)
      let site = m.infos[i].site
      inc costsAt(m, site).kept
      if number > costsAt(m, site).lastKept: costsAt(m, site).lastKept = number
  result = @[]
  for i in 0 ..< m.costs.len:
    if m.costs[i].blocks > 0 or m.costs[i].copied > 0: result.add (m.sites[i].pos, m.costs[i])

proc sitePos*(m: Memory; site: Site): SrcPos = m.sites[int(site)].pos
proc siteName*(m: Memory; site: Site): string = m.sites[int(site)].name

proc onSameLine*(m: Memory; a, b: Site): bool =
  a == b or sitePos(m, a).line == sitePos(m, b).line and sitePos(m, a).file == sitePos(m, b).file

proc freeze*(m: var Memory; p: Pointer) =
  ## Constant after it is initialised.
  let e = entry(m, p.prov)
  if e.live: e.frozen = true

proc isConst*(m: Memory; p: Pointer): bool = m.allocs[int(p.prov)].class == ConstData

proc siteOf*(m: Memory; id: AllocId): Site = m.infos[int(id)].site

proc track*(m: var Memory; p: Pointer) =
  ## Writes to this variable leave events.
  let e = entry(m, p.prov)
  if not e.live: return
  e.frozen = true
  e.tracked = true
  let site = siteOf(m, p.prov)
  for s in m.trackedVars:
    if s == site: return
  m.trackedVars.add site
  m.trackedSizes.add int(e.size)

proc maskOf(n: int): uint8 {.inline.} = uint8((1'u32 shl uint32(n)) - 1'u32)

proc maskBits(n: int): uint64 {.inline.} =
  if n >= 8: high(uint64) else: (1'u64 shl uint64(8 * n)) - 1'u64

proc byteIds(a: Alloc): ByteIds {.inline.} = cast[ByteIds](addr a.cells[cellCount(a.size)])

proc readIds(a: Alloc; off, n: int; ids: var ByteProv) =
  for i in 0 ..< n:
    let at = off + i
    if a.perByte:
      ids[i] = byteIds(a)[at]
    else:
      let part = (a.cells[at shr 3].provMask shr uint8(at and 7)) and 1'u8
      ids[i] = if part != 0'u8: a.cells[at shr 3].prov else: NoAlloc

proc summarize(a: Alloc; off, n: int; c: var Chunk) {.noinline.} =
  ## Fills the provenance of `c` from the ids of the bytes.
  c.prov = NoAlloc
  c.provMask = 0'u8
  c.mixed = false
  let ids = byteIds(a)
  for i in 0 ..< n:
    let id = ids[off + i]
    if id != NoAlloc:
      if c.provMask == 0'u8: c.prov = id
      elif c.prov != id: c.mixed = true
      c.provMask = c.provMask or (1'u8 shl uint8(i))

proc readChunk(a: Alloc; off, n: int): Chunk {.inline.} =
  ## 1 to 8 bytes at any offset.
  let i = off shr 3
  let shift = off and 7
  let keep = maskOf(n)
  result = Chunk(bits: a.cells[i].bits shr uint64(8 * shift), prov: a.cells[i].prov,
                 init: (a.cells[i].init shr uint8(shift)) and keep,
                 provMask: (a.cells[i].provMask shr uint8(shift)) and keep, mixed: false)
  if shift + n > 8:
    let up = 8 - shift
    result.bits = result.bits or (a.cells[i+1].bits shl uint64(8 * up))
    result.init = result.init or ((a.cells[i+1].init shl uint8(up)) and keep)
    let upper = (a.cells[i+1].provMask shl uint8(up)) and keep
    if upper != 0'u8:
      if result.provMask == 0'u8: result.prov = a.cells[i+1].prov
      elif result.prov != a.cells[i+1].prov: result.mixed = true
      result.provMask = result.provMask or upper
  result.bits = result.bits and maskBits(n)
  if a.perByte: summarize(a, off, n, result)
  elif result.provMask == 0'u8: result.prov = NoAlloc

proc useByteIds(m: var Memory; a: var Alloc) {.noinline.} =
  ## One id per byte from now on. Moves the cells.
  if a.perByte: return
  let n = cellCount(a.size)
  let cells = newBig(m.pool, n, sizeof(Cell) + 8 * sizeof(AllocId))
  if cells == nil: quit "lengi: out of memory"
  let ids = cast[ByteIds](addr cells[n])
  for i in 0 ..< n:
    cells[i] = a.cells[i]
    for k in 0 ..< 8:
      if ((cells[i].provMask shr uint8(k)) and 1'u8) != 0'u8: ids[8 * i + k] = cells[i].prov
  dropCells m.pool, a.cells, n, false
  a.cells = cells
  a.perByte = true

proc writePart(m: var Memory; a: var Alloc; off, n: int; c: Chunk) {.inline.} =
  ## The bytes must be in one cell. A mixed chunk needs its ids written after it.
  let shift = off and 7
  let mask = maskOf(n) shl uint8(shift)
  let bits = maskBits(n) shl uint64(8 * shift)
  var cell = addr a.cells[off shr 3]
  let provMask = (c.provMask shl uint8(shift)) and mask
  let others = cell.provMask and not mask
  if provMask != 0'u8 and others != 0'u8 and cell.prov != c.prov and not a.perByte:
    useByteIds(m, a)
    cell = addr a.cells[off shr 3]
  cell.bits = (cell.bits and not bits) or ((c.bits shl uint64(8 * shift)) and bits)
  cell.init = (cell.init and not mask) or ((c.init shl uint8(shift)) and mask)
  if a.perByte:
    let ids = byteIds(a)
    for k in 0 ..< n:
      ids[off + k] = if ((c.provMask shr uint8(k)) and 1'u8) != 0'u8: c.prov else: NoAlloc
  else:
    cell.provMask = others or provMask
    if provMask != 0'u8: cell.prov = c.prov

proc upperPart(c: Chunk; n: int): Chunk =
  ## Without the first `n` bytes.
  Chunk(bits: c.bits shr uint64(8 * n), prov: c.prov, init: c.init shr uint8(n), provMask: c.provMask shr uint8(n),
        mixed: false)

proc writeChunk(m: var Memory; a: var Alloc; off, n: int; c: Chunk) {.inline.} =
  let room = 8 - (off and 7)
  if n <= room:
    writePart(m, a, off, n, c)
  else:
    writePart(m, a, off, room, c)
    writePart(m, a, off + room, n - room, upperPart(c, room))

proc checkRead*(m: var Memory; p: Pointer; size: int; align = 1): Failure {.inline.} =
  ## The checks of a read, without the read.
  if fits(entry(m, p.prov)[], p, size, align): ok()
  else: checkSlowly(m, settled(m, p), size, align)

proc checkSlowly(m: var Memory; p: Pointer; size, align: int): Failure {.noinline.} =
  if wake(m, p.prov) and fits(entry(m, p.prov)[], p, size, align): ok()
  else: accessError(m, p, size, align, false)

# The interpreter loop tries the `try` procs first. They build no `Failure` and give false when nothing was done, then
# `loadScalar` and `storeScalar` find the error or do the rare case. Those for 8 bytes are inline.

proc tryLoad8*(m: var Memory; p: Pointer; dest: var Scalar): bool {.inline.} =
  ## 8 initialised bytes.
  let e = entry(m, p.prov)
  let off = p.address - e.base
  if off >= e.size or e.size - off < 8'u64 or ((off or p.address) and 7'u64) != 0'u64 or e.perByte: return false
  let cell = addr e.cells[int(off shr 3)]
  if cell.init != 0xff'u8: return false
  dest.bits = cell.bits
  dest.init = true
  dest.prov = if cell.provMask == 0xff'u8: cell.prov else: NoAlloc
  result = true

proc tryStore8*(m: var Memory; p: Pointer; v: Scalar): bool {.inline.} =
  ## 8 initialised bytes.
  let e = entry(m, p.prov)
  let off = p.address - e.base
  if off >= e.size or e.size - off < 8'u64 or ((off or p.address) and 7'u64) != 0'u64 or e.perByte or e.frozen:
    return false
  let cell = addr e.cells[int(off shr 3)]
  cell.bits = v.bits
  cell.prov = v.prov
  cell.init = 0xff'u8
  cell.provMask = if v.prov != NoAlloc: 0xff'u8 else: 0'u8
  result = true

proc tryLoad*(m: var Memory; p: Pointer; size, align: int; dest: var Scalar): bool =
  let e = entry(m, p.prov)
  if size > 8 or not fits(e[], p, size, align): return false
  let off = int(p.address - e.base)
  let full = maskOf(size)
  let shift = off and 7
  if shift + size <= 8 and not e.perByte:   # all in one cell
    let cell = addr e.cells[off shr 3]
    let mask = full shl uint8(shift)
    dest.bits = (cell.bits shr uint64(8 * shift)) and maskBits(size)
    dest.init = (cell.init and mask) == mask
    dest.prov = if (cell.provMask and mask) == mask: cell.prov else: NoAlloc
    return true
  let c = readChunk(e[], off, size)
  dest.bits = c.bits
  dest.init = c.init == full
  dest.prov = if c.provMask == full and not c.mixed: c.prov else: NoAlloc
  result = true

proc tryStore*(m: var Memory; p: Pointer; size, align: int; v: Scalar): bool =
  let e = entry(m, p.prov)
  if size > 8 or e.frozen or not fits(e[], p, size, align): return false
  let off = int(p.address - e.base)
  let full = maskOf(size)
  writeChunk(m, e[], off, size, Chunk(bits: v.bits, prov: v.prov, init: if v.init: full else: 0'u8,
                                      provMask: if v.prov != NoAlloc: full else: 0'u8, mixed: false))
  result = true

proc loadScalar*(m: var Memory; p: Pointer; size, align: int; dest: var Scalar): Failure =
  ## `size` is at most 8. Uninitialised bytes only clear `dest.init`. `dest.prov` is set if all bytes have the same id,
  ## also for a part of a pointer, so a loop that copies single bytes keeps pointers intact.
  if tryLoad(m, p, size, align, dest): return ok()
  if p.prov == AnyAlloc: return loadScalar(m, settled(m, p), size, align, dest)
  if wake(m, p.prov): return loadScalar(m, p, size, align, dest)
  result = accessError(m, p, size, align, false)
  if not result.failed:
    if size > 8: result = fail(Unsupported, p.prov, "scalar of " & $size & " bytes")
    else: dest = number(0)

proc loadNoted*(m: var Memory; p: Pointer; size, align: int; dest: var Scalar): Failure =
  ## `loadScalar` that leaves an event for the first read of a block. The caller has to look at it.
  if tryLoad(m, p, size, align, dest): return ok()
  let q = settled(m, p)
  let first = entry(m, q.prov).unread
  result = loadScalar(m, q, size, align, dest)
  if first:
    m.event.kind = FirstRead
    m.event.id = q.prov

template unhidden(m: var Memory; id: AllocId; store: untyped) {.untyped.} =
  ## Stores into a block that stays unread.
  let isWatched = entry(m, id).tracked
  entry(m, id).tracked = false
  discard wake(m, id)
  store
  hide m, id
  entry(m, id).tracked = isWatched

proc storeScalar*(m: var Memory; p: Pointer; size, align: int; v: Scalar): Failure =
  ## Storing a scalar with `init` false makes the bytes uninitialised.
  if tryStore(m, p, size, align, v): return ok()
  if p.prov == AnyAlloc: return storeScalar(m, settled(m, p), size, align, v)
  if entry(m, p.prov).unread:
    fillsCopy m, p.prov, int(p.address - entry(m, p.prov).base), size
    unhidden m, p.prov: result = storeScalar(m, p, size, align, v)
    return
  if isTracked(entry(m, p.prov)[]):
    if not m.counting: return storeTracked(m, p, size, align, v)
    noteChanged m, p.prov
    return storeScalar(m, p, size, align, v)
  result = accessError(m, p, size, align, true)
  if not result.failed and size > 8: result = fail(Unsupported, p.prov, "scalar of " & $size & " bytes")

proc writtenEvent(id: AllocId; v: Scalar): BlockEvent =
  BlockEvent(kind: Written, old: 0'u64, now: 0'u64, id: id, value: v, source: nilPointer())

proc copiedEvent*(id: AllocId; source: Pointer): BlockEvent =
  BlockEvent(kind: Copied, old: 0'u64, now: 0'u64, id: id, value: unset(), source: source)

template thawed(e: AllocPtr; store: untyped) {.untyped.} =
  ## Stores into the tracked block.
  e.frozen = false
  store
  e.frozen = true

proc hits(m: Memory; e: AllocPtr; p: Pointer; size: int): bool =
  let off = int(p.address - e.base)
  off <= m.trackOffset and m.trackOffset < off + size

proc storeTracked(m: var Memory; p: Pointer; size, align: int; v: Scalar): Failure {.noinline.} =
  let e = entry(m, p.prov)
  if m.trackOffset >= 0:
    thawed e: result = storeScalar(m, p, size, align, v)
    if not result.failed and hits(m, e, p, size): m.event = writtenEvent(p.prov, v)
    return
  var old = number(0)
  let isFirst = p.address == e.base and size == 8 and tryLoad(m, p, 8, 8, old) and old.init
  thawed e: result = storeScalar(m, p, size, align, v)
  if isFirst and not result.failed:
    m.event = BlockEvent(kind: Stored, old: old.bits, now: v.bits, id: p.prov, value: v, source: nilPointer())

proc siteOf(m: Memory; a: AllocPtr): Site =
  let i = (cast[int](a) - cast[int](unsafeAddr m.allocs[0])) div sizeof(Alloc)
  result = m.infos[i].site

proc originOf(m: Memory; s: AllocPtr; at: int): AllocId =
  ## Of an unset byte. `AnyAlloc` if it is not known.
  let cell = addr s.cells[at shr 3]
  if s.perByte or cell.provMask != 0'u8 or int32(cell.prov) > 0'i32: AnyAlloc
  elif cell.prov == NoAlloc: asOrigin(siteOf(m, s))
  else: cell.prov

proc isUnset(a: AllocPtr; at: int): bool {.inline.} =
  ((a.cells[at shr 3].init shr uint8(at and 7)) and 1'u8) == 0'u8

proc originIn(m: Memory; s: AllocPtr; off, n: int): AllocId =
  ## Of all unset bytes in this part, `NoAlloc` if there are none.
  result = NoAlloc
  for at in off ..< off + n:
    if isUnset(s, at):
      let one = originOf(m, s, at)
      if result == NoAlloc: result = one
      elif result != one: return AnyAlloc

proc setOrigin(m: Memory; d: AllocPtr; off, n: int; origin: AllocId) {.noinline.} =
  ## Some of the bytes, which are all in one cell, have just lost their value.
  let cell = addr d.cells[off shr 3]
  if d.perByte or cell.provMask != 0'u8: return
  let first = off and not 7
  let before = originIn(m, d, first, off - first)
  let behind = originIn(m, d, off + n, min(first + 8, int(d.size)) - off - n)
  cell.prov = if (before == NoAlloc or before == origin) and (behind == NoAlloc or behind == origin): origin
              else: AnyAlloc

proc copyChunk(m: var Memory; dest, src: AllocPtr; destOff, srcOff, n: int) =
  let c = readChunk(src[], srcOff, n)
  if c.mixed:
    var ids = default(ByteProv)
    readIds(src[], srcOff, n, ids)
    useByteIds(m, dest[])
    writePart(m, dest[], destOff, n, c)
    for i in 0 ..< n: byteIds(dest[])[destOff + i] = ids[i]
  else:
    # before the write, which may be to the same cell
    let origin = if c.init == maskOf(n): NoAlloc else: originIn(m, src, srcOff, n)
    writePart(m, dest[], destOff, n, c)
    if origin != NoAlloc: setOrigin m, dest, destOff, n, origin

proc nameCells(d: AllocPtr; site: Site; first, count: int) {.noinline.} =
  ## The cells came from a big block, whose cells do not name it.
  for i in first ..< first + count:
    let cell = addr d.cells[i]
    if cell.init != 0xff'u8 and cell.provMask == 0'u8 and cell.prov == NoAlloc: cell.prov = asOrigin(site)

proc copyForward(m: var Memory; d, s: AllocPtr; destOff, srcOff, size: int) =
  var done = 0
  if ((destOff or srcOff) and 7) == 0 and not d.perByte and not s.perByte:
    let to = destOff shr 3
    let start = srcOff shr 3
    for i in 0 ..< size shr 3: d.cells[to + i] = s.cells[start + i]
    if s.size > uint64(8 * PoolCells): nameCells d, siteOf(m, s), to, size shr 3
    done = size and not 7
  while done < size:
    let n = min(size - done, 8 - ((destOff + done) and 7))
    copyChunk(m, d, s, destOff + done, srcOff + done, n)
    done += n

proc copyBackward(m: var Memory; d, s: AllocPtr; destOff, srcOff, size: int) =
  ## For a destination that overlaps the end of the source.
  var left = size
  while left > 0:
    let part = (destOff + left) and 7
    let n = min(left, if part == 0: 8 else: part)
    left -= n
    copyChunk(m, d, s, destOff + left, srcOff + left, n)

proc originAt*(m: var Memory; p: Pointer; n: int): Site =
  ## Where the unset ones of these bytes began, `NoSite` if it is not known.
  let q = settled(m, p)
  let e = entry(m, q.prov)
  if not fits(e[], q, n, 1): return NoSite
  let origin = originIn(m, e, int(q.address - e.base), n)
  result = if int32(origin) < 0'i32: Site(-int32(origin)) else: NoSite

proc nameOrigin*(m: var Memory; p: Pointer; n: int; site: Site) =
  ## For up to 8 bytes that were just stored, some without a value.
  let q = settled(m, p)
  let e = entry(m, q.prov)
  if not fits(e[], q, n, 1): return
  let origin = if site == NoSite: AnyAlloc else: asOrigin(site)
  let off = int(q.address - e.base)
  let first = min(n, 8 - (off and 7))
  if originIn(m, e, off, first) != NoAlloc: setOrigin m, e, off, first, origin
  if first < n and originIn(m, e, off + first, n - first) != NoAlloc: setOrigin m, e, off + first, n - first, origin

proc copyBytes*(m: var Memory; dest, src: Pointer; size: int; destAlign = 1; srcAlign = 1): Failure =
  ## memmove semantics. Copies the state of the bytes too.
  let d = entry(m, dest.prov)
  let s = entry(m, src.prov)
  if not fits(s[], src, size, srcAlign) or d.frozen or not fits(d[], dest, size, destAlign):
    if src.prov == AnyAlloc or dest.prov == AnyAlloc:
      return copyBytes(m, settled(m, dest), settled(m, src), size, destAlign, srcAlign)
    if size > 0 and wake(m, src.prov): return copyBytes(m, dest, src, size, destAlign, srcAlign)
    if d.unread:
      fillsCopy m, dest.prov, int(dest.address - d.base), size
      unhidden m, dest.prov: result = copyBytes(m, dest, src, size, destAlign, srcAlign)
      return
    if isTracked(d[]):
      if m.counting:
        noteChanged m, dest.prov
        return copyBytes(m, dest, src, size, destAlign, srcAlign)
      thawed d: result = copyBytes(m, dest, src, size, destAlign, srcAlign)
      if not result.failed and hits(m, d, dest, size):
        m.event = copiedEvent(dest.prov, settled(m, src) + (m.trackOffset - int(dest.address - d.base)))
      return
    result = accessError(m, src, size, srcAlign, false)
    if not result.failed: result = accessError(m, dest, size, destAlign, true)
    return
  let destOff = int(dest.address - d.base)
  let srcOff = int(src.address - s.base)
  if dest.address > src.address and dest.address - src.address < uint64(size):
    copyBackward(m, d, s, destOff, srcOff, size)
  else:
    copyForward(m, d, s, destOff, srcOff, size)
  result = ok()

proc allocateCopy*(m: var Memory; src: Pointer; size, align: int; site: Site; dest: var Pointer): Failure =
  ## A new variable with the contents of `src`.
  dest = allocate(m, size, align, StackVar, site)
  result = ok()
  if size > 0:
    let s = entry(m, src.prov)
    let d = entry(m, dest.prov)
    if fits(s[], src, size, align) and d.size != 0'u64: copyForward(m, d, s, 0, int(src.address - s.base), size)
    else: result = copyBytes(m, dest, src, size, 1, align)

proc fillBytes*(m: var Memory; dest: Pointer; size: int; value: uint8): Failure =
  let d = entry(m, dest.prov)
  if d.frozen or not fits(d[], dest, size, 1):
    if dest.prov == AnyAlloc: return fillBytes(m, settled(m, dest), size, value)
    if d.unread:
      fillsCopy m, dest.prov, int(dest.address - d.base), size
      unhidden m, dest.prov: result = fillBytes(m, dest, size, value)
      return
    if isTracked(d[]):
      if m.counting:
        noteChanged m, dest.prov
        return fillBytes(m, dest, size, value)
      thawed d: result = fillBytes(m, dest, size, value)
      if not result.failed and hits(m, d, dest, size): m.event = writtenEvent(dest.prov, number(int(value)))
      return
    return accessError(m, dest, size, 1, true)
  let c = Chunk(bits: uint64(value) * 0x0101010101010101'u64, prov: NoAlloc, init: 0xff'u8, provMask: 0'u8,
                mixed: false)
  let off = int(dest.address - d.base)
  var done = 0
  while done < size:
    let n = min(size - done, 8 - ((off + done) and 7))
    writePart(m, d[], off + done, n, c)
    done += n
  result = ok()

proc addOrigin*(m: Memory; event: Event; site: Site; dest: var seq[Origin]) =
  let info = m.sites[int(site)]
  if info.pos.file.len == 0: return
  var callers: seq[SrcPos] = @[]
  for c in info.callers:
    if c != NoSite: callers.add sitePos(m, c)
  dest.add Origin(event: event, pos: info.pos, callers: callers)

proc origins*(m: Memory; id: AllocId): seq[Origin] =
  ## Where it was allocated and freed, as far as that is known.
  result = @[]
  if not known(m, id): return
  addOrigin m, Allocated, m.infos[int(id)].site, result
  if not m.allocs[int(id)].live: addOrigin m, Freed, m.infos[int(id)].freedSite, result

proc allocatedAt*(m: Memory; id: AllocId): SrcPos =
  if known(m, id): sitePos(m, m.infos[int(id)].site) else: noPos()

proc allocationSite*(m: Memory; id: AllocId): Site =
  if known(m, id): m.infos[int(id)].site else: NoSite

proc blockNumber*(m: Memory; id: AllocId): int =
  ## For `--track`, 0 if it is no heap block.
  if known(m, id): int(m.infos[int(id)].number) else: 0

proc isAlive*(m: Memory; id: AllocId): bool =
  int(id) > 0 and int(id) < m.allocs.len and m.allocs[int(id)].live

proc reach(m: var Memory; address: Pointer; seen: var seq[bool]; todo: var seq[AllocId]) =
  let p = settled(m, address)
  if not known(m, p.prov): return
  let i = int(p.prov)
  if seen[i] or not m.allocs[i].live or isStale(m.allocs[i], p.address): return
  seen[i] = true
  todo.add p.prov

template eachPointer(m: Memory; id: AllocId; p, at, body: untyped) {.untyped.} =
  ## Everything in this allocation that is a pointer, and its offset. Pointers can be at any offset.
  let a = unsafeAddr m.allocs[int(id)]
  let size = int(a.size)
  var ids = default(ByteProv)
  var run = 0            # bytes with the same id before `off`
  var last = NoAlloc
  var off = 0
  while off < size:
    let n = min(8, size - off)
    let mask = a.cells[off shr 3].provMask
    if not a.perByte and mask == 0'u8:
      run = 0
    else:
      readIds(a[], off, n, ids)
      for i in 0 ..< n:
        run = if ids[i] == last: run + 1 else: 1
        last = ids[i]
        if run >= 8 and last != NoAlloc:
          let at = off + i - 7
          let p = Pointer(address: readChunk(a[], at, 8).bits, prov: last)
          body
    off += n

proc follow(m: var Memory; id: AllocId; seen: var seq[bool]; todo: var seq[AllocId]) =
  ## Reaches everything a pointer in this allocation points to.
  eachPointer m, id, p, at:
    reach(m, p, seen, todo)

proc offsetOfPointer(m: var Memory; id, target: AllocId): int =
  ## Where the allocation refers to `target`.
  result = 0
  eachPointer m, id, p, at:
    if settled(m, p).prov == target: return at

proc countWord*(m: Memory; id: AllocId; dest: var uint64): bool =
  ## The first word of a block for the object of a `ref`. False if this is another block, or the word is no number.
  let a = unsafeAddr m.allocs[int(id)]
  if not a.live or not a.counted or a.size < 8'u64 or a.perByte: return false
  dest = a.cells[0].bits
  result = a.cells[0].init == 0xff'u8 and a.cells[0].provMask == 0'u8

proc countPointers*(m: var Memory): seq[int32] =
  ## By the id of an allocation: how many pointers to it there are in the live ones, at any offset.
  result = newSeq[int32](m.allocs.len)
  for i in 1 ..< m.allocs.len:
    if m.allocs[i].live and m.allocs[i].cells != nil:
      eachPointer m, AllocId(i), p, at:
        let q = settled(m, p)
        if known(m, q.prov) and not isStale(m.allocs[int(q.prov)], q.address): inc result[int(q.prov)]

proc noneSeen*(m: Memory): seq[bool] = newSeq[bool](m.allocs.len)

proc references*(m: var Memory; id: AllocId; seen: var seq[bool]): seq[AllocId] =
  ## The live allocations that pointers in this one point to, each of them once. `seen` is `noneSeen`, also afterwards.
  result = @[]
  follow m, id, seen, result
  for target in result: seen[int(target)] = false

proc wayTo*(m: var Memory; roots: seq[Pointer]; goal: AllocId): seq[(AllocId, int)] =
  ## A shortest way of references from one of the roots to the block: each allocation with the offset of the pointer to
  ## the next one. Empty if there is none. The last one is the block itself, its offset is 0.
  result = @[]
  for i in 1 ..< m.allocs.len: discard wake(m, AllocId(i))
  var seen = noneSeen(m)
  var todo: seq[AllocId] = @[]
  for root in roots: reach(m, root, seen, todo)
  var before = newSeq[int](todo.len)
  for i in 0 ..< before.len: before[i] = -1
  var i = 0
  while i < todo.len and todo[i] != goal:
    follow(m, todo[i], seen, todo)
    while before.len < todo.len: before.add i
    inc i
  if i == todo.len: return
  var backwards: seq[AllocId] = @[]
  while i >= 0:
    backwards.add todo[i]
    i = before[i]
  for k in countdown(backwards.len - 1, 0):
    result.add (backwards[k], if k > 0: offsetOfPointer(m, backwards[k], backwards[k-1]) else: 0)

proc blockOf*(m: Memory; number: int): AllocId =
  ## The live heap block with this number, or `NoAlloc`.
  result = NoAlloc
  for i in 1 ..< m.allocs.len:
    if int(m.infos[i].number) == number and m.allocs[i].live: return AllocId(i)

proc leaks*(m: var Memory; roots: seq[Pointer]): seq[AllocId] =
  ## Live heap blocks that are not reachable from the roots, ordered by id.
  for i in 1 ..< m.allocs.len: discard wake(m, AllocId(i))
  var seen = newSeq[bool](m.allocs.len)
  var todo: seq[AllocId] = @[]
  for i in 0 ..< roots.len: reach(m, roots[i], seen, todo)
  while todo.len > 0:
    let id = todo.pop()
    follow(m, id, seen, todo)
  result = @[]
  for i in 1 ..< m.allocs.len:
    if m.allocs[i].live and m.allocs[i].class == HeapBlock and not seen[i]: result.add AllocId(i)
