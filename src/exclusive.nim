## For `--exclusive`: the parameters whose location must not change behind their back while the call runs.
##
## A call of a proc with a `var` parameter gives the parameter an id of its own, a loan. The pointers made from the
## parameter have this id too, so a write with any other id comes from outside. `memory.nim` finds the allocation behind
## the id.
##
## Such a pointer can stay in memory after the call. An id is therefore used again only when no pointer has it and no
## other loan came from it, see `forgetLoans` in `memory.nim`.
##
## A correct program can also reach the location by a pointer that lies in it, or in memory that it refers to: a list
## whose last node points back to the list. Nothing tells such a write from one that comes from outside. So a loan
## whose location leads back to its own allocation gives no report.

import std / tables
import values

type
  LoanKind* = enum
    VarLoan,       ## a `var` or `out` parameter
    ValueLoan      ## a large parameter that is not `var`, passed as a pointer

  Clash* = enum
    NoClash,
    ReadsChange,      ## the parameter reads a byte that was changed from outside
    LosesChange       ## it overwrites such a byte that it had read before the change, and not after it

  ByteState* = enum
    Seen, Changed

  Relation* = enum      ## of a pointer to a loan
    Outside,
    ByParam,            ## made from the parameter
    Unsure              ## from a loan that had ended before, the pointer was kept somewhere

  Loan* = object
    id*: AllocId
    owner*: AllocId        ## the allocation
    ownerBase*, ownerSize*: uint64
    recycled*: bool        ## its id had an earlier loan
    parent*: AllocId       ## the active loan that the argument came from, or `NoAlloc`
    address*: uint64
    size*: int
    kind*: LoanKind
    active*: bool
    isFree*: bool          ## nothing has the id
    leadsBack*: bool       ## the memory that the location refers to has a pointer to the owner
    walked*: int           ## cells that were read to find that out
    startedAt*, endedAt*: int64
    oldestEnd*: int64      ## when the first of the loans ended that the argument came from and that are not `parent`
    thread*: int32
    name*: int32           ## `Site` of the parameter
    bytes*: seq[set[ByteState]]
    changedAt*: int32      ## `Site` of the last write from outside, 0 if it is not known

  Loans* = object
    on*: bool
    list*: seq[Loan]
    byOwner: Table[int32, seq[int32]]       ## the active ones, indexes in `list`
    free: seq[int32]                        ## indexes in `list`
    ended: int                              ## how many since the last look for free ones
    limit: int                              ## of `ended`
    clock: int64                            ## counts the beginnings and ends
    thread*: int32                          ## the running one
    intruded*: seq[int]                     ## loans that the last instruction changed, `eval.nim` adds where
    clashed*: int                           ## the loan of the error

const
  MaxLoan* = 65536   ## bytes
  Waiting = 8192     ## ended loans
  Never* = high(int64)

proc initLoans*(): Loans =
  Loans(on: false, list: @[], byOwner: initTable[int32, seq[int32]](), free: @[], ended: 0,
        limit: Waiting, clock: 0'i64, thread: 0'i32, intruded: @[], clashed: 0)

proc takeFree*(l: var Loans): int =
  ## The number of a loan whose id can be used again, or -1.
  if l.free.len == 0: return -1
  result = int(l.free.pop())

proc wantsFree*(l: Loans): bool {.inline.} = l.free.len == 0 and l.ended >= l.limit

proc release*(l: var Loans; used: seq[bool]; work: int) =
  ## `used`: by the number of the loan. `work` is what it took to find them, the next time comes after as many loans.
  for i in 0 ..< l.list.len:
    if not used[i] and not l.list[i].isFree:
      l.list[i].isFree = true
      l.list[i].parent = NoAlloc
      l.free.add int32(i)
  l.ended = 0
  l.limit = max(Waiting, work div 8)

proc begin*(l: var Loans; i: int) =
  let owner = int32(l.list[i].owner)
  inc l.clock
  l.list[i].startedAt = l.clock
  l.list[i].active = true
  l.list[i].thread = l.thread
  l.list[i].changedAt = 0'i32
  l.list[i].bytes = newSeq[set[ByteState]](l.list[i].size)
  var others = l.byOwner.getOrDefault(owner, newSeq[int32](0))
  others.add int32(i)
  l.byOwner[owner] = others

proc finish*(l: var Loans; i: int): bool =
  ## True if no other loan of the allocation is active.
  let owner = int32(l.list[i].owner)
  inc l.clock
  l.list[i].endedAt = l.clock
  l.list[i].active = false
  l.list[i].bytes = @[]
  var others: seq[int32] = @[]
  for k in l.byOwner.getOrDefault(owner, newSeq[int32](0)):
    if int(k) != i: others.add k
  result = others.len == 0
  if result: l.byOwner.del owner
  else: l.byOwner[owner] = others
  inc l.ended

proc activeOf*(l: Loans; owner: AllocId): seq[int32] = l.byOwner.getOrDefault(int32(owner), newSeq[int32](0))

proc part(a: Loan; address: uint64; size: int; first, last: var int) =
  ## The bytes of the loan that belong to this access, first ..< last.
  let start = cast[int64](address) - cast[int64](a.address)
  first = int(max(start, 0'i64))
  last = int(min(start + int64(size), int64(a.size)))

proc noteRead*(a: var Loan; address: uint64; size: int): Clash =
  ## By the parameter.
  result = NoClash
  var first, last = 0
  part a, address, size, first, last
  for i in first ..< last:
    if Changed in a.bytes[i]: result = ReadsChange
    a.bytes[i] = {Seen}

proc noteWrite*(a: var Loan; address: uint64; size: int): Clash =
  ## By the parameter.
  result = NoClash
  var first, last = 0
  part a, address, size, first, last
  for i in first ..< last:
    if Changed in a.bytes[i] and Seen in a.bytes[i]: result = LosesChange
    a.bytes[i] = {}

proc overwrite*(a: var Loan; address: uint64; size: int) =
  ## It is not known if the parameter did it.
  var first, last = 0
  part a, address, size, first, last
  for i in first ..< last: a.bytes[i] = {}

proc isKnownChange*(a: Loan; address: uint64): bool = Changed in a.bytes[int(address - a.address)]

proc noteChange*(a: var Loan; address: uint64) =
  ## A byte of the location has another value after a write from outside.
  a.bytes[int(address - a.address)].incl Changed
  a.changedAt = 0'i32

proc setChanged*(l: var Loans; site: int32) =
  ## Where the last write from outside was.
  for k in 0 ..< l.intruded.len: l.list[l.intruded[k]].changedAt = site
  l.intruded = @[]

proc changedAt*(l: Loans): int32 = l.list[l.clashed].changedAt
