## What a call with `...` in the declaration passes. A register has no type, so such a call keeps the kinds of all its
## arguments, and a format or `va_arg` compares what it reads with them.
##
## A C function of the program finds the arguments in a block of memory, see `takeVariable` in eval.nim. The block has a
## site of its own for each call and called function. So a `va_list` leads to the kinds wherever the program has it, and
## nothing is left to clean up when the block is gone.

import std / [tables, strutils]
import values, memory

type
  ArgKind* = enum
    AnyArg,            ## not known, fits to everything
    IntArg,            ## of 4 bytes
    ZeroArg,           ## the constant 0 of 4 bytes, which programs write for a nil pointer
    LongArg,           ## an integer of 8 bytes
    FloatArg, PointerArg, StructArg,
    SmallArg,          ## only for `va_arg`: an integer below 4 bytes
    Float32Arg         ## the same for `float`

  ArgList = object
    kinds: int32           ## index in `kinds`
    first: int32           ## the number of arguments in front of the block
    call: Site

  Passed* = object
    ## Of the C function that runs now.
    kinds: int32           ## 0: nothing is known
    shift: int32           ## its argument `i` is argument `i + shift` of the call with the kinds
    call: Site             ## that call if it is another one, else `NoSite`

  ArgLists* = object
    kinds: seq[string]     ## a character for each argument, the first list is empty
    ids: Table[string, int32]
    lists: Table[int, ArgList]     ## by the site of the block
    sites: Table[uint64, Site]     ## of the block, by kinds, call and function
    passed*: Passed

proc initArgLists*(): ArgLists =
  ArgLists(kinds: @[""], ids: initTable[string, int32](), lists: initTable[int, ArgList](),
           sites: initTable[uint64, Site](), passed: Passed(kinds: 0'i32, shift: 0'i32, call: NoSite))

proc idOf*(a: var ArgLists; kinds: string): int16 =
  ## The number of the list, 0 after the 32767 different ones that an instruction can name.
  let known = a.ids.getOrDefault(kinds, -1'i32)
  if known >= 0'i32: return int16(known)
  if a.kinds.len > int(high(int16)): return 0'i16
  result = int16(a.kinds.len)
  a.ids[kinds] = int32(result)
  a.kinds.add kinds

proc passes*(a: var ArgLists; kinds: int32) {.inline.} =
  ## A C function is called with these arguments.
  a.passed = Passed(kinds: kinds, shift: 0'i32, call: NoSite)

proc argSite*(a: var ArgLists; m: var Memory; own: Site; kinds: int32; first: int; call: Site): Site =
  ## For the block of a call. `own` is the site of the parameter `...`.
  const Limit = 1'i32 shl 24
  if kinds == 0'i32 or int32(own) >= Limit or int32(call) >= Limit: return own
  let key = (uint64(kinds) shl 48) or (uint64(int32(call)) shl 24) or uint64(int32(own))
  result = a.sites.getOrDefault(key, NoSite)
  if result == NoSite:
    result = newSite(m, siteName(m, own), sitePos(m, own))
    a.sites[key] = result
    a.lists[int(int32(result))] = ArgList(kinds: kinds, first: int32(first), call: call)

proc findList(a: ArgLists; m: var Memory; p: Pointer; list: var ArgList; index: var int): bool =
  ## The list whose block has the address `p`, and which argument that is.
  result = false
  let p = settled(m, p)
  var base, size = 0'u64
  bounds m, p.prov, base, size
  if size == 0'u64 or p.address < base: return
  list = a.lists.getOrDefault(int(int32(siteOf(m, p.prov))), ArgList(kinds: 0'i32, first: 0'i32, call: NoSite))
  index = int(list.first) + int((p.address - base) div 8'u64)
  result = list.kinds != 0'i32

proc passesList*(a: var ArgLists; m: var Memory; at: Pointer; fixed: int) =
  ## The C function that runs gets the arguments from the address `at` on behind `fixed` others.
  var list = ArgList(kinds: 0'i32, first: 0'i32, call: NoSite)
  var index = 0
  if findList(a, m, at, list, index):
    a.passed = Passed(kinds: list.kinds, shift: int32(index - fixed), call: list.call)
  else: passes a, 0'i32

proc describe(k: ArgKind): string =
  case k
  of AnyArg: "a value"
  of IntArg, ZeroArg: "an integer of 4 bytes"
  of LongArg: "an integer of 8 bytes"
  of FloatArg: "a double"
  of PointerArg: "a pointer"
  of StructArg: "a struct"
  of SmallArg: "an integer of less than 4 bytes"
  of Float32Arg: "a float of 4 bytes"

proc fits(wanted, given: ArgKind): bool =
  ## Without the cases that C does not define but that work on all systems lengi knows: the lower half of an integer of 8
  ## bytes, and a pointer as a number or the reverse.
  if wanted == AnyArg or given == AnyArg: return true
  case wanted
  of IntArg, ZeroArg: result = given in {IntArg, ZeroArg, LongArg, PointerArg}
  of LongArg: result = given in {LongArg, PointerArg}
  of PointerArg: result = given in {PointerArg, LongArg, ZeroArg}
  else: result = given == wanted

proc givenAt(a: ArgLists; kinds: int32; index: int): ArgKind {.inline.} =
  if index >= 0 and index < a.kinds[int(kinds)].len: ArgKind(ord(a.kinds[int(kinds)][index])) else: AnyArg

proc wrongKind(reader: string; wanted, given: ArgKind; index: int; call: Site): Failure =
  failure(BadCall, reader & " reads " & describe(wanted) & ", but argument " & $(index + 1) & " of the call is " &
          describe(given), NoAlloc, int32(call))

proc fitsPassed*(a: ArgLists; index: int; wanted: ArgKind): bool {.inline.} =
  ## A format reads argument `index` of the running C function.
  a.passed.kinds == 0'i32 or fits(wanted, givenAt(a, a.passed.kinds, index + int(a.passed.shift)))

proc wrongPassed*(a: ArgLists; index: int; wanted: ArgKind; what: string): Failure =
  ## `what` is the part of the format.
  let index = index + int(a.passed.shift)
  wrongKind(what & " in the format", wanted, givenAt(a, a.passed.kinds, index), index, a.passed.call)

proc checkNext*(a: ArgLists; m: var Memory; at: Pointer; wanted: ArgKind): Failure =
  ## `va_arg` reads the argument at the address `at`.
  var list = ArgList(kinds: 0'i32, first: 0'i32, call: NoSite)
  var index = 0
  let isKnown = findList(a, m, at, list, index)
  result = ok()
  if wanted == SmallArg or wanted == Float32Arg:
    result = failure(BadCall, "va_arg reads " & describe(wanted) & ", but C passes it as " &
                     (if wanted == SmallArg: "an int" else: "a double"), NoAlloc, int32(list.call))
  elif isKnown:
    let given = givenAt(a, list.kinds, index)
    if not fits(wanted, given): result = wrongKind("va_arg", wanted, given, index, list.call)

proc isWrongKind*(f: Failure): bool =
  ## For the report.
  f.kind == BadCall and f.msg.find(" reads ") >= 0 and f.msg.find(", but ") >= 0
