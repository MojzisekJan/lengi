## Where the value of a register came from. Used when a check has rejected the value, so nothing is recorded in advance:
## the instructions in front of the error tell it, as long as only one of them can have set the register.

import values, memory, code, peephole

const
  AtStart* = -1      ## the register has its value since the proc was called
  Unclear* = -2

  Moves* = {OpMov, OpSext8, OpSext16, OpSext32, OpZext8, OpZext16, OpZext32}
  Loads* = {OpLoad8, OpLoadU, OpLoadS, OpLoadValid}

proc changes*(i: Instr; r: int32): bool =
  ## The register may have another value after the instruction.
  case i.op
  of OpNop, OpStore, OpStoreI, OpStoreBits, OpCopy, OpZero, OpBound, OpSwitch, OpLock, OpTrack, OpCount, OpSeen, OpRet,
     OpRetAgg, OpNoReturn, OpStop, OpUnsupported, OpLenStored: false
  of OpCall, OpCallReady, OpCallPtr, OpExtern, OpIntrinsic: i.c == r or r >= i.b
  of OpOvf: i.a == r or i.imm == int64(r)
  of OpJmpOut, OpRelease: r >= i.b and r < i.c
  else: not isJump(i.op) and i.a == r

proc jumpsTo*(m: Machine; i: Instr; target: int): bool =
  if isJump(i.op): return int(i.a) == target
  result = false
  if i.op == OpSwitch:
    let t = int(i.c)
    for k in 0 ..< m.tables[t].len:
      if int(m.tables[t][k]) == target: return true

proc definition*(m: Machine; p: ProcPtr; at: int; r: int32): int =
  ## The instruction that set the register before the one at `at`, if it is the same one on all ways there.
  const Ways = 200     ## a proc with more of them is rare, and each one costs a pass over its code
  let isTarget = markTargets(m, p)
  var seen = newSeq[bool](p.code.len + 1)
  var open = @[at]
  result = Unclear
  var ways = 0
  while open.len > 0:
    var k = open[open.len-1]
    open.shrink open.len - 1
    var found = Unclear
    while found == Unclear:
      if isTarget[k]:
        if seen[k]: break
        seen[k] = true
        inc ways
        if ways > Ways: return Unclear
        for i in 0 ..< p.code.len:
          if jumpsTo(m, p.code[i], k):
            if changes(p.code[i], r): return Unclear
            open.add i
      if k == 0: found = AtStart
      else:
        dec k
        if p.code[k].op in {OpJmp, OpJmpOut, OpRet, OpRetAgg, OpNoReturn, OpStop}: break
        if changes(p.code[k], r): found = k
    if found != Unclear:
      if result != Unclear and result != found: return Unclear
      result = found

proc writesMemory(op: Op): bool =
  op in {OpStore, OpStoreI, OpStoreBits, OpCopy, OpZero, OpCall, OpCallReady, OpCallPtr, OpExtern, OpIntrinsic,
         OpRetAgg, OpThreadVar}

proc isUnchanged(m: Machine; p: ProcPtr; first, now: int): bool =
  ## The memory is as it was at `first`: the program came from there to `now` step by step, without a write.
  if first >= now: return false
  let isTarget = markTargets(m, p)
  for k in first + 1 .. now:
    if isTarget[k] or k < now and writesMemory(p.code[k].op): return false
  result = true

type
  Registers* = object
    ## Of a proc that is running.
    p*: ProcPtr
    r*: Regs
    now*: int       ## the instruction where they have these values
    lost*: int32    ## from this one on they belong to another proc

proc valueAt*(m: Machine; s: Registers; at: int; r: int32; depth: int; dest: var Scalar): bool

proc loadedFrom*(m: Machine; s: Registers; at, depth: int; dest: var Pointer): bool =
  ## The address of the load at `at`.
  var base = unset()
  result = valueAt(m, s, at, s.p.code[at].b, depth, base) and base.init
  dest = toPointer(base) + int(s.p.code[at].imm)

proc valueAt*(m: Machine; s: Registers; at: int; r: int32; depth: int; dest: var Scalar): bool =
  ## The value in front of the instruction at `at`, computed again if the register has another one now.
  result = false
  if depth > 20: return
  let d = definition(m, s.p, at, r)
  if d == Unclear: return
  if r < s.lost and definition(m, s.p, s.now, r) == d:
    dest = s.r[int(r)]
    return true
  if d == AtStart: return
  let i = s.p.code[d]
  case i.op
  of OpConst: dest = number(int(i.imm))
  of OpAddrConst: dest = toScalar(m.consts[int(i.imm)])
  of OpMov, OpObject: return valueAt(m, s, d, i.b, depth + 1, dest)
  of OpLea, OpArray:
    if not valueAt(m, s, d, i.b, depth + 1, dest): return
    dest = toScalar(toPointer(dest) + int(i.imm))
  of OpIndex:
    var index = unset()
    if not valueAt(m, s, d, i.b, depth + 1, dest) or not valueAt(m, s, d, i.c, depth + 1, index): return
    dest = toScalar(toPointer(dest) + int(cast[int64](index.bits) * i.imm))
  of OpLoad8:
    if s.lost != high(int32) or not isUnchanged(m, s.p, d, s.now): return   # a called proc may have written too
    var p = nilPointer()
    return loadedFrom(m, s, d, depth + 1, p) and not loadScalar(m.mem, p, 8, 8, dest).failed
  else: return
  result = true
