## For `--lost-updates`: a thread reads a variable under a lock, releases the lock, takes it again and writes a value
## that it has computed from the old one, although another thread wrote the variable in between. That write is lost.
##
## Every access is under the lock, so this is no data race. It is only reported when the new value comes from the old
## one, as far as the instructions between the two show it: through registers, calls and results, not through memory.
## A thread that reads the variable again after it took the lock has seen the other write. And a place that was chosen
## by a variable that has changed since then, such as the top of a stack, has nothing to do with the old value.

import std / tables
import values, memory, code, peephole, lockorder, backwards

type
  Reading = object
    prov: AllocId
    size: int
    lock: uint64
    section: int           ## which time the lock was held
    version: int           ## of the variable
    code: int              ## the address of the instruction
    stamp: int
    site*: Site

  Writing = object
    prov: AllocId
    size: int
    version: int
    stamp: int
    thread: int
    locks: seq[uint64]
    site: Site

  LostUpdates* = object
    readings: seq[Table[uint64, Reading]]    ## by thread and address: the last one, if it was under a lock
    writings: Table[uint64, Writing]         ## the last one
    places: seq[Table[int, uint64]]          ## by thread and instruction: what it has read last
    stamp: int                               ## the number of accesses
    limit: int                               ## of `writings`, then the ones to freed memory are dropped

  Lost* = object
    code*: int             ## of the instruction that has read
    readAt*, writtenAt*: Site
    thread*: int           ## the other one
    lock*: uint64
    since*: int            ## the number of the access that has read

  Caller* = object
    ## A call that has not come back. `base` is the register of the caller where those of the called proc begin.
    p*: ProcPtr
    pc*, base*: int

const Most = 100_000

proc initLostUpdates*(): LostUpdates =
  LostUpdates(readings: @[], writings: initTable[uint64, Writing](), places: @[], stamp: 0, limit: Most)

proc isThere(m: Memory; id: AllocId; address: uint64): bool =
  var base, size = 0'u64
  bounds m, id, base, size
  address - base < size

proc dropFreed*(u: var LostUpdates; m: Memory) =
  ## Now and then: what is known about memory that is gone.
  if u.writings.len < u.limit: return
  var writings = initTable[uint64, Writing]()
  for address, w in pairs(u.writings):
    if isThere(m, w.prov, address): writings[address] = w
  u.writings = ensureMove(writings)
  for i in 0 ..< u.readings.len:
    var readings = initTable[uint64, Reading]()
    for address, r in pairs(u.readings[i]):
      if isThere(m, r.prov, address): readings[address] = r
    u.readings[i] = ensureMove(readings)
  u.limit = max(Most, 2 * u.writings.len)

proc hasRead*(u: var LostUpdates; me: int; p: Pointer; size: int; held: seq[HeldLock]; code: int; site: Site) =
  while u.readings.len <= me:
    u.readings.add initTable[uint64, Reading]()
    u.places.add initTable[int, uint64]()
  inc u.stamp
  u.places[me][code] = p.address
  if held.len == 0:
    u.readings[me].del p.address
    return
  let lock = held[held.len-1]
  var version = 0
  if u.writings.hasKey(p.address): version = u.writings.getOrQuit(p.address).version
  u.readings[me][p.address] = Reading(prov: p.prov, size: size, lock: lock.lock.address, section: lock.number,
                                      version: version, code: code, site: site, stamp: u.stamp)

proc hasWritten*(u: var LostUpdates; me: int; p: Pointer; size: int; held: seq[HeldLock]; site: Site;
                 lost: var Lost): bool =
  ## True when a write of another thread came between the last reading of this thread and now, each of them under the
  ## lock.
  result = false
  inc u.stamp
  let isKnown = u.writings.hasKey(p.address)
  var version = 0
  if isKnown:
    let w = u.writings.getOrQuit(p.address)
    version = w.version
    if me < u.readings.len and u.readings[me].hasKey(p.address):
      let r = u.readings[me].getOrQuit(p.address)
      # an instruction that has read another variable since then, as in a proc `get(i)`, gives the value of that one
      let isLast = u.places[me].getOrDefault(r.code, 0'u64) == p.address
      if isLast and r.prov == p.prov and w.prov == p.prov and r.size == size and w.size == size and
          w.version > r.version and w.thread != me and w.locks.find(r.lock) >= 0:
        for h in held:
          if h.lock.address == r.lock and h.number != r.section:
            result = true
            lost = Lost(code: r.code, readAt: r.site, writtenAt: w.site, thread: w.thread, lock: r.lock, since: r.stamp)
  var locks: seq[uint64] = @[]
  for h in held: locks.add h.lock.address
  u.writings[p.address] = Writing(prov: p.prov, size: size, version: version + 1, thread: me, locks: locks, site: site,
                                  stamp: u.stamp)
  if me < u.readings.len: u.readings[me].del p.address

# --- where the new value comes from

type Search = object
  target: int              ## 0: every load counts, they go to `loads`
  loads: seq[int]
  seen: seq[(int, int32)]

proc definitions(m: Machine; p: ProcPtr; at: int; r: int32): seq[int] =
  ## All instructions that can have set the register before the one at `at`. -1: it is a parameter.
  let isTarget = markTargets(m, p)
  var seen = newSeq[bool](p.code.len + 1)
  var open = @[at]
  result = @[]
  while open.len > 0:
    var k = open.pop()
    while true:
      if isTarget[k]:
        if seen[k]: break
        seen[k] = true
        for i in 0 ..< p.code.len:
          if jumpsTo(m, p.code[i], k):
            if changes(p.code[i], r): result.add i
            else: open.add i
      if k == 0:
        result.add -1
        break
      dec k
      if p.code[k].op in {OpJmp, OpJmpOut, OpRet, OpRetAgg, OpNoReturn, OpStop}: break
      if changes(p.code[k], r):
        result.add k
        break

proc calledProc(m: Machine; i: Instr): nil ProcPtr =
  if i.op == OpCall: addr m.procs[int(i.a)][]
  elif i.op == OpCallReady: cast[ProcPtr](i.imm)
  else: nil

proc comesFrom(m: Machine; s: var Search; p: ProcPtr; at: int; r: int32; callers: seq[Caller]): bool =
  result = false
  if callers.len > 40 or s.seen.len > 300: return
  for d in definitions(m, p, at, r):
    if d < 0:
      if callers.len == 0: continue
      var rest = callers
      let c = rest.pop()
      if comesFrom(m, s, c.p, c.pc, int32(c.base) + r, rest): return true
      continue
    let here = cast[int](addr p.code[d])
    if here == s.target: return true
    if p.code[d].op in Loads: s.loads.add here
    if s.seen.find((here, r)) >= 0: continue
    s.seen.add (here, r)
    let i = p.code[d]
    var sources: seq[int32] = @[]
    case i.op
    of OpMov, OpSext8, OpSext16, OpSext32, OpZext8, OpZext16, OpZext32, OpToBool, OpNot, OpNeg, OpNotBool, OpFloatConv,
       OpAddI, OpSubI, OpMulI, OpAndI, OpOrI, OpXorI, OpShlI, OpShrSI, OpShrUI, OpDivSI, OpDivUI, OpModSI, OpModUI,
       OpLea, OpObject, OpArray: sources.add i.b
    of OpAdd, OpSub, OpMul, OpAnd, OpOr, OpXor, OpShl, OpShrS, OpShrU, OpDivS, OpDivU, OpModS, OpModU, OpFloat, OpOvf,
       OpIndex:
      sources.add i.b
      sources.add i.c
    of OpFuse:
      sources.add i.b
      sources.add i.c
      sources.add int32(i.imm)
    of OpIntrinsic:
      if i.c == r:
        for k in 0 ..< int(i.imm): sources.add i.b + int32(k)
    of OpCall, OpCallReady:
      let q = calledProc(m, i)
      if i.c == r and q != nil and q.ready:
        var inner = callers
        inner.add Caller(p: p, pc: d, base: int(i.b))
        for k in 0 ..< q.code.len:
          if q.code[k].op == OpRet and q.code[k].b >= 0'i32 and comesFrom(m, s, q, k, q.code[k].b, inner): return true
    else: discard
    for b in sources:
      if comesFrom(m, s, p, d, b, callers): return true

proc isFromReading*(m: Machine; lost: Lost; p: ProcPtr; pc: int; callers: seq[Caller]): bool =
  ## The store at `pc` writes a value that comes from the one that was read.
  let i = p.code[pc]
  if i.op != OpStore: return false
  var s = Search(target: lost.code, loads: @[], seen: @[])
  result = comesFrom(m, s, p, pc, i.b, callers)

proc isChosenAnew*(m: Machine; u: LostUpdates; me: int; lost: Lost; p: ProcPtr; pc: int; callers: seq[Caller]): bool =
  ## The address of the store at `pc` comes from a variable that has changed since the reading, such as the length of a
  ## stack. Then the store puts something new into a place that happens to be the same.
  var s = Search(target: 0, loads: @[], seen: @[])
  discard comesFrom(m, s, p, pc, p.code[pc].a, callers)
  result = false
  for load in s.loads:
    let place = u.places[me].getOrDefault(load, 0'u64)
    if place != 0'u64 and u.writings.hasKey(place) and u.writings.getOrQuit(place).stamp > lost.since: return true
