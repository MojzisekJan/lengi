## The reference count changes of `--costs`: how often each line and each proc raised and lowered the count of a `ref`
## object, and how many of the increments were cancelled.
##
## Every increment of an object waits on a stack of that object. A decrement takes the newest one off, which is the
## one it undoes: the count was never lower in between. The increment is cancelled if three things hold. Both ran in
## the same call of a proc. Both counted the same value: one instruction of the proc put the reference into a
## register, and the two changes took it from there. Neither is a call of `GC_ref` or `GC_unref`. Then this call left
## the count as it found it, and the object would have lived as long without the pair.
## A pair that spans two calls hands a reference from one proc to another and does not count, with one exception:
## a value that a proc got as a parameter is the value of its caller, so the pair belongs to the call of the caller.
## A reference that was read from memory twice is not known to be the same.
##
## The stack is only right while every change of the count is seen. So each entry knows the count it left, and a
## decrement that finds another count drops the stack of that object.

import std / tables
import values

const
  UnknownValue* = -2'i32
  NotAsked* = -3'i32
  FirstParam* = -10'i32      ## as a value: the first parameter of the proc, the next ones are below

type
  RefCounts* = object
    incs*, decs*, cancels*: int

  Counted* = object
    ## A value in a register of a running proc: one instruction put it there, and that value has not changed since.
    call*: int             ## the number of the call of the proc, 0 if it has none
    value*: int32          ## the instruction, `FirstParam` minus the number of a parameter, or `UnknownValue`

  Waiting = object
    counted: array[2, Counted]   ## the reference that got the new count, under both of its names
    site, owner: int32
    below: int32           ## the increment before it on the same object, or -1. The next free entry in the free list
    count: int64           ## the word of the object after the increment
    param: int32           ## the parameter of `owner` that the value came through, index in `params`, or -1

  ParamCount* = object
    owner*, index*: int32  ## the proc and the number of its parameter
    cancels*: int

  ParamRow* = object
    name*, owner*: string  ## of the parameter and of its proc
    cancels*: int

  RefCosts* = object
    unknown*: bool         ## the program counts in a way that is not followed, nothing can be said
    calls: int
    current: seq[seq[int]] ## by thread and depth of the frame: the number of the call that runs there
    waiting: seq[Waiting]
    free: int32
    newest: Table[int32, int32]    ## by the number of a heap block: its newest increment in `waiting`
    sites*: seq[RefCounts]         ## by `Site`
    owners*: seq[RefCounts]        ## by the number that `ownerOf` gave to a proc
    ownerIds: Table[int, int32]
    ownerNames*: seq[string]       ## "" for the top level of a module
    ownerPlaces*: seq[SrcPos]
    ownerKeys*: seq[int]
    lines: seq[int8]               ## by `Site`: 0 not read yet, 2 if the line calls `GC_ref` or `GC_unref`, else 1
    values: Table[int, int32]      ## by proc, instruction and register, see `valueAt`
    params*: seq[ParamCount]
    paramIds: Table[int, int32]

proc initRefCosts*(): RefCosts =
  RefCosts(unknown: false, calls: 0, current: @[], waiting: @[], free: -1'i32, newest: initTable[int32, int32](),
           sites: @[], owners: @[], ownerIds: initTable[int, int32](), ownerNames: @[], ownerPlaces: @[],
           ownerKeys: @[],
           lines: @[], values: initTable[int, int32](), params: @[], paramIds: initTable[int, int32]())

proc entered*(c: var RefCosts; thread, depth: int) =
  ## A call of a proc begins in this frame.
  while c.current.len <= thread: c.current.add @[]
  while c.current[thread].len <= depth: c.current[thread].add 0
  inc c.calls
  c.current[thread][depth] = c.calls

proc callAt*(c: RefCosts; thread, depth: int): int =
  ## 0 for a frame that began before the calls were numbered.
  if thread < c.current.len and depth < c.current[thread].len: c.current[thread][depth] else: 0

proc ownerOf*(c: var RefCosts; key: int; name: string; place: SrcPos): int32 =
  ## The number of a proc, `key` is its address.
  result = c.ownerIds.getOrDefault(key, -1'i32)
  if result < 0'i32:
    result = int32(c.owners.len)
    c.ownerIds[key] = result
    c.owners.add RefCounts(incs: 0, decs: 0, cancels: 0)
    c.ownerNames.add name
    c.ownerPlaces.add place
    c.ownerKeys.add key

proc at(c: var RefCosts; site: int32): var RefCounts =
  while c.sites.len <= int(site): c.sites.add RefCounts(incs: 0, decs: 0, cancels: 0)
  result = c.sites[int(site)]

proc release(c: var RefCosts; i: int32) =
  c.waiting[int(i)].below = c.free
  c.free = i

proc forget(c: var RefCosts; number: int32) =
  var i = c.newest.getOrDefault(number, -1'i32)
  if i < 0'i32: return
  c.newest.del number
  while i >= 0'i32:
    let below = c.waiting[int(i)].below
    release c, i
    i = below

proc incremented*(c: var RefCosts; number, site, owner: int32; before: int64; param: int32;
                  counted: array[2, Counted]) =
  ## The count word of heap block `number` was `before`. The second value is the copy that a `=dup` returns.
  inc at(c, site).incs
  inc c.owners[int(owner)].incs
  let entry = Waiting(counted: counted, site: site, owner: owner, below: c.newest.getOrDefault(number, -1'i32),
                      count: before + 1'i64, param: param)
  var i = c.free
  if i >= 0'i32:
    c.free = c.waiting[int(i)].below
    c.waiting[int(i)] = entry
  else:
    i = int32(c.waiting.len)
    c.waiting.add entry
  c.newest[number] = i

proc same(a, b: Counted): bool = a.call == b.call and a.call != 0 and a.value == b.value and a.value != UnknownValue

proc decremented*(c: var RefCosts; number, site, owner: int32; before: int64; counted: Counted) =
  ## `before` is 0 for the last reference, the object is freed then.
  inc at(c, site).decs
  inc c.owners[int(owner)].decs
  let i = c.newest.getOrDefault(number, -1'i32)
  if i < 0'i32: return
  let undone = c.waiting[int(i)]
  if before == 0'i64 or undone.count != before:
    forget c, number
    return
  if undone.below >= 0'i32: c.newest[number] = undone.below
  else: c.newest.del number
  release c, i
  if same(undone.counted[0], counted) or same(undone.counted[1], counted):
    inc at(c, undone.site).cancels
    inc c.owners[int(undone.owner)].cancels
    if undone.param >= 0'i32 and same(undone.counted[0], counted): inc c.params[int(undone.param)].cancels

proc knowsLine*(c: RefCosts; site: int32): bool = int(site) < c.lines.len and c.lines[int(site)] != 0'i8

proc noteLine*(c: var RefCosts; site: int32; isManual: bool) =
  ## The line of the program at this site names `GC_ref` or `GC_unref`, or not.
  while c.lines.len <= int(site): c.lines.add 0'i8
  c.lines[int(site)] = if isManual: 2'i8 else: 1'i8

proc isManualLine*(c: RefCosts; site: int32): bool = c.lines[int(site)] == 2'i8

proc paramId*(c: var RefCosts; owner, index: int32): int32 =
  let key = (int(owner) shl 32) or int(index)
  result = c.paramIds.getOrDefault(key, -1'i32)
  if result < 0'i32:
    result = int32(c.params.len)
    c.paramIds[key] = result
    c.params.add ParamCount(owner: owner, index: index, cancels: 0)

proc valueKey(owner: int32; pc: int; reg: int32): int = (int(owner) shl 44) or (pc shl 20) or int(reg)

proc valueAt*(c: RefCosts; owner: int32; pc: int; reg: int32): int32 =
  ## What `keepValue` got for the register at the instruction `pc` of this proc, `NotAsked` if it was not asked yet.
  if pc < (1 shl 24) and int(reg) < (1 shl 20): c.values.getOrDefault(valueKey(owner, pc, reg), NotAsked) else: NotAsked

proc keepValue*(c: var RefCosts; owner: int32; pc: int; reg, value: int32) =
  if pc < (1 shl 24) and int(reg) < (1 shl 20): c.values[valueKey(owner, pc, reg)] = value
