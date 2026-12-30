## Makes the code of a proc shorter after `lower.nim`: jumps to jumps, needless marks of uninitialised variables, and
## parameters that need no copy.

import code

proc inverted(i: Instr; target: int32): Instr =
  ## The jump with the opposite condition.
  result = i
  result.a = target
  case i.op
  of OpJTrue: result.op = OpJFalse
  of OpJFalse: result.op = OpJTrue
  of OpJEq: result.op = OpJNe
  of OpJNe: result.op = OpJEq
  of OpJLtS, OpJLeS, OpJLtU, OpJLeU:
    result.b = i.c
    result.c = i.b
    result.op = if i.op == OpJLtS: OpJLeS elif i.op == OpJLeS: OpJLtS elif i.op == OpJLtU: OpJLeU else: OpJLtU
  of OpJEqI: result.op = OpJNeI
  of OpJNeI: result.op = OpJEqI
  of OpJLtSI: result.op = OpJGeSI
  of OpJGeSI: result.op = OpJLtSI
  of OpJLeSI: result.op = OpJGtSI
  of OpJGtSI: result.op = OpJLeSI
  of OpJLtUI: result.op = OpJGeUI
  of OpJGeUI: result.op = OpJLtUI
  of OpJLeUI: result.op = OpJGtUI
  of OpJGtUI: result.op = OpJLeUI
  else: discard

proc finalTarget(p: Proc; at: int32): int32 =
  ## Follows jumps to jumps. A loop of them stays.
  result = at
  for _ in 1 .. 8:
    if p.code[int(result)].op != OpJmp or p.code[int(result)].a == result: return
    result = p.code[int(result)].a

proc shortenJumps(m: Machine; p: Proc) =
  for i in 0 ..< p.code.len:
    if isJump(p.code[i].op): p.code[i].a = finalTarget(p, p.code[i].a)
    elif p.code[i].op == OpSwitch:
      let t = int(p.code[i].c)
      for k in 0 ..< m.tables[t].len: m.tables[t][k] = finalTarget(p, m.tables[t][k])

proc markTargets*(m: Machine; p: ProcPtr): seq[bool] =
  result = newSeq[bool](p.code.len + 1)
  for i in 0 ..< p.code.len:
    if isJump(p.code[i].op): result[int(p.code[i].a)] = true
    elif p.code[i].op == OpSwitch:
      let t = int(p.code[i].c)
      for k in 0 ..< m.tables[t].len: result[int(m.tables[t][k])] = true

proc invertJumps(m: Machine; p: Proc) =
  ## `if c: goto X; goto Y; X:` becomes `if not c: goto Y; X:`.
  let isTarget = markTargets(m, addr p[])
  for i in 0 ..< p.code.len - 1:
    if isCondJump(p.code[i].op) and int(p.code[i].a) == i + 2 and p.code[i+1].op == OpJmp and not isTarget[i+1]:
      p.code[i] = inverted(p.code[i], p.code[i+1].a)
      p.code[i+1].op = OpNop

proc writesOnlyA(op: Op): bool =
  ## `a` gets a value that depends on `b` and `c` at most.
  op in {OpConst, OpAddrConst, OpUninit, OpMov, OpLoad8, OpLoadU, OpLoadS, OpLoadValid, OpLoadBits, OpLea, OpIndex,
         OpFloat, OpFloatConv, OpArray, OpObject} or
    (op >= OpSext8 and op <= OpSetLeU)

proc reads(i: Instr; r: int32): bool =
  ## The instruction uses the value of the register. True also for operations that are not known here.
  case i.op
  of OpNop, OpConst, OpAddrConst, OpUninit, OpJmp, OpJmpOut, OpAlloc, OpTemp, OpRelease, OpNoReturn, OpStop,
     OpUnsupported: false
  of OpMov, OpSext8, OpSext16, OpSext32, OpZext8, OpZext16, OpZext32, OpToBool,
     OpAddI, OpSubI, OpMulI, OpAndI, OpOrI, OpXorI, OpShlI, OpShrSI, OpShrUI, OpDivSI, OpDivUI, OpModSI, OpModUI,
     OpNot, OpNeg, OpNotBool, OpFloatConv, OpJTrue, OpJFalse,
     OpJEqI, OpJNeI, OpJLtSI, OpJLeSI, OpJGtSI, OpJGeSI, OpJLtUI, OpJLeUI, OpJGtUI, OpJGeUI,
     OpSwitch, OpLoad8, OpLoadU, OpLoadS, OpLoadValid, OpLoadBits, OpLea, OpBound, OpRet, OpCount, OpArray, OpObject: i.b == r
  of OpStoreI, OpZero: i.a == r
  of OpStore, OpStoreBits, OpCopy: i.a == r or i.b == r
  of OpCall, OpCallReady: r >= i.b   # the arguments, above them are the registers of the called proc
  else: i.a == r or i.b == r or i.c == r or i.imm == int64(r)

proc usesOperand(i: Instr; r: int32): bool =
  ## Like `reads` for an instruction that `writesOnlyA`.
  case i.op
  of OpAdd, OpSub, OpMul, OpAnd, OpOr, OpXor, OpShl, OpShrS, OpShrU, OpDivS, OpDivU, OpModS, OpModU,
     OpSetEq, OpSetNe, OpSetLtS, OpSetLeS, OpSetLtU, OpSetLeU, OpFloat, OpIndex: i.b == r or i.c == r
  else: reads(i, r)

proc removeUninits(p: Proc) =
  ## Drops each OpUninit whose register gets a value before anything reads it. Walks from the end to the start, so
  ## `writtenAt` tells what comes next for a register: its next value, or 0 if it is read before or a jump may come.
  var count = 0
  for i in 0 ..< p.code.len:
    if p.code[i].op == OpUninit: count = max(count, int(p.code[i].a) + 1)
  if count == 0: return
  var writtenAt = newSeq[int](count)
  var stopAt = p.code.len     # what is written behind it does not count
  var last = -1               # no register above it is written before `stopAt`
  for k in countdown(p.code.len - 1, 0):
    let i = p.code[k]
    if i.op == OpUninit:
      if writtenAt[int(i.a)] > 0 and writtenAt[int(i.a)] < stopAt: p.code[k].op = OpNop
    let isOneWrite = writesOnlyA(i.op)
    if isOneWrite or i.op == OpCall:
      let to = int(if isOneWrite: i.a else: i.c)
      if to >= 0 and to < count:
        writtenAt[to] = k
        last = max(last, to)
    if isOneWrite or i.op in {OpStore, OpStoreI, OpStoreBits}:
      for r in [int64(i.a), int64(i.b), int64(i.c), i.imm]:
        if r >= 0'i64 and r < int64(count):
          let isUsed = if isOneWrite: usesOperand(i, int32(r)) else: reads(i, int32(r))
          if isUsed: writtenAt[int(r)] = 0
    elif i.op == OpCall:
      for r in max(int(i.b), 0) .. last: writtenAt[r] = 0     # all that `reads` tells
      last = min(last, int(i.b) - 1)
    elif i.op != OpNop:
      stopAt = k
      last = -1

proc removeNops(m: Machine; p: Proc) =
  var newPos = newSeqOfCap[int32](p.code.len + 1)
  var n = 0'i32
  for i in 0 ..< p.code.len:
    newPos.add n
    if p.code[i].op != OpNop: inc n
  if int(n) == p.code.len: return
  for i in 0 ..< p.code.len:
    var one = p.code[i]
    if isJump(one.op): one.a = newPos[int(one.a)]
    elif one.op == OpSwitch:
      for k in 0 ..< m.tables[int(one.c)].len:
        m.tables[int(one.c)][k] = newPos[int(m.tables[int(one.c)][k])]
    if one.op != OpNop:
      let to = int(newPos[i])
      p.code[to] = one
      p.lines[to] = p.lines[i]
  p.code.shrink int(n)
  p.lines.shrink int(n)

proc writesOnlyLocals(p: Proc; i: Instr): bool =
  ## Registers and variables of the proc itself. A call may write anything.
  case i.op
  of OpCall, OpCallReady, OpCallPtr, OpExtern, OpIntrinsic, OpThreadVar, OpLock, OpTestHooks, OpTestLaws, OpBroken,
     OpCompared, OpLend: false
  of OpCopy, OpZero, OpStore, OpStoreI, OpStoreBits: i.a >= p.slotLo and i.a < p.tempHi
  else: true

proc isOnlyLoadedFrom(p: Proc; reg: int32): bool =
  ## The register is used for nothing but as the address to load or copy from. So the address does not leave the proc.
  result = true
  for k in 0 ..< p.code.len:
    let i = p.code[k]
    if i.op in {OpLoad8, OpLoadU, OpLoadS, OpLoadValid, OpLoadBits, OpCopy, OpRetAgg}:
      if i.a == reg or (i.op == OpRetAgg and i.c == reg): return false
    elif writesOnlyA(i.op):
      if i.a == reg or usesOperand(i, reg): return false
    elif reads(i, reg): return false

proc borrowParams(p: Proc) =
  ## Spares the copy of an aggregate parameter. The proc must not write the parameter, which `isOnlyLoadedFrom` tells.
  ## It must not write anything else outside of it either: another pointer may lead to the same memory of the caller,
  ## and then the proc would see the change that its copy does not have.
  for k in 0 ..< p.code.len:
    if not writesOnlyLocals(p, p.code[k]): return
  var copied: seq[AggParam] = @[]
  for i in 0 ..< p.aggParams.len:
    if p.aggParams[i].size >= 0'i64 and isOnlyLoadedFrom(p, p.aggParams[i].reg): p.borrowed.add p.aggParams[i]
    else: copied.add p.aggParams[i]
  p.aggParams = copied

proc trace(p: Proc) =
  ## Lets `eval.nim` note every branch and comparison.
  for i in 0 ..< p.code.len:
    let op = p.code[i].op
    if isCondJump(op) or op == OpSwitch or (op >= OpSetEq and op <= OpSetLeU):
      p.code[i].k = uint8(ord(op))
      p.code[i].op = OpTraced

proc untrace*(p: Proc) =
  ## Gives the code back as `backwards.nim` knows it.
  for i in 0 ..< p.code.len:
    if p.code[i].op == OpTraced: p.code[i].op = Op(p.code[i].k)

proc improve*(m: Machine; p: Proc) =
  shortenJumps m, p
  invertJumps m, p
  removeUninits p
  for i in 0 ..< p.code.len:
    if p.code[i].op == OpJmp and int(p.code[i].a) == i + 1: p.code[i].op = OpNop
  removeNops m, p
  borrowParams p
  if m.traced: trace p
