## Turns the Leng body of a proc into instructions. All names, types, offsets and jump targets are resolved here. This
## module has the statements, `expressions.nim` the rest.

import std / [tables, sets, strutils]
import platform, values, memory, modules, layout, code, symbols, emitter, expressions, peephole, partial, cfiles
import hookcheck, lawcheck, contracts, exclusive

proc stmt(c: var Lower; n: Cursor)

proc lastChild(n: Cursor): Cursor =
  ## The node must have one.
  var k = sub(n)
  result = k
  while k.hasMore:
    result = k
    skip k

proc blockStmt(c: var Lower; n: Cursor) =
  openBlock c
  stmt c, n
  closeBlock c

proc namedLabel(c: var Lower; s: SymId): int32 =
  result = c.named.getOrDefault(s, -1'i32)
  if result < 0'i32:
    result = newLabel(c)
    c.named[s] = result

proc onError(c: var Lower; action: Cursor) =
  if action.kind == DotToken: return
  let past = newLabel(c)
  let e = load(c, errvPlace(c))
  emit c, OpJFalse, past, e.reg, 0'i32
  blockStmt c, action
  here c, past

proc needsMemory(c: Lower; s: SymId; ty: Ty): bool = ty.kind == TAgg or c.taken.contains(s)

proc newHome(c: var Lower; n: Cursor; s: SymId; pragmas: Cursor; ty: Ty): Val =
  ## Memory or a register for the variable that `n` declares.
  if not needsMemory(c, s, ty): return regVal(tmp(c), ty)
  let align = if cursorIsNil(ty.cur): ty.align else: int32(declAlign(c.m.layout, pragmas, ty.cur))
  result = memVal(c.slot, 0'i64, ty, align)
  inc c.slot
  let name = symName(c.m.prog, s)
  emit c, OpAlloc, result.reg, 0'i32, 0'i32, newVar(c, name, ty, align, n)
  if isTracked(c.m, name, n): emit c, OpTrack, result.reg, 0'i32, 0'i32

proc unsetName(c: var Lower; s: SymId; n: Cursor): int64 =
  ## For OpUninit.
  int64(int32(unsetFrom(newSite(c.m.mem, symName(c.m.prog, s), posOf(c.m.prog, n))).prov))

proc setFirstValue(c: var Lower; v: Val; value: Cursor; s: SymId; n: Cursor) =
  if value.kind == DotToken:
    if v.kind == VReg: emit c, OpUninit, v.reg, 0'i32, 0'i32, unsetName(c, s, n)
  elif value.stmtKind == OnerrS:
    let r = call(c, second(value), v, Anywhere)
    if isScalar(v.ty): store c, v, r
    onError c, sub(value)
  elif v.kind == VReg: store c, v, expr(c, value, v.reg)
  else: build c, v, value

proc assignValue(c: var Lower; dest, v: Val) =
  if v.kind == VMem: copyAgg c, dest, v else: store c, dest, v

proc variableArray(c: var Lower; n: Cursor; s: SymId; ty: Ty; bytes: Cursor) =
  ## `T a[n]` in a C file, the value of the declaration is the size.
  let size = inReg(c, expr(c, bytes))
  setLocal c, s, memVal(c.slot, 0'i64, ty, ty.align)
  emit c, OpAllocBytes, c.slot, size, 0'i32, newVar(c, symName(c.m.prog, s), ty, ty.align, n)
  inc c.slot

proc variable(c: var Lower; n: Cursor) =
  var one = n
  let d = takeVarDecl(one)
  let s = symId(d.name, c.m.prog.pool)
  let start = c.next
  # A variable without a type has that of its value. So the value is computed first, and not again later.
  let isInferred = d.typ.kind == DotToken and d.value.kind != DotToken and d.value.stmtKind != OnerrS
  let inferredValue = if isInferred: expr(c, d.value) else: none(voidTy())
  let ty = if isInferred: inferredValue.ty else: tyOf(c.m, d.typ)
  if ty.kind == TFlex and d.value.kind != DotToken:
    variableArray c, n, s, ty, d.value
    c.next = start
    return
  if ty.kind in {TBad, TVoid, TFlex}:
    unknownType c, "type of variable " & symName(c.m.prog, s), ty
    return
  let isInNewReg = inferredValue.kind == VReg and inferredValue.reg >= start
  let v = if isInNewReg and not needsMemory(c, s, ty): inferredValue else: newHome(c, n, s, d.pragmas, ty)
  setLocal c, s, v
  when FusesProducts: c.types[s] = varType(c.m.layout, n, c.types)
  let next = c.next
  if isInferred: assignValue c, v, inferredValue
  else: setFirstValue c, v, d.value, s, n
  if d.value.exprKind == AddrC and unpar(sub(d.value)).exprKind == DotC and c.length != NoLength:
    c.lengths[s] = (c.length, c.lengthOf)
  c.next = next

proc programVariable(c: var Lower; n: Cursor) =
  ## A variable of a proc that lives as long as the program: `gvar`, `tvar`, `const`, and a `var` that is `(static)`.
  ## It gets its first value once, before it is used for the first time.
  let s = symId(sub(n), c.m.prog.pool)
  if not hasDecl(c.m.prog, s): setDecl c.m.prog, s, n
  elif findDecl(c.m.prog, s).toUniqueId != n.toUniqueId:
    unsupported c, tagName(c.m.prog.tags, resolvedTagId(n)) & " in a proc with a name that is declared twice: " &
      c.m.prog.pool.symString(s)
    return
  setNoLocal c, s

proc assignObject(c: var Lower; lhs, rhs: Cursor) =
  ## The new value may be computed from the old one, so nothing is written before all fields are known.
  let ty = tyOf(c.m, sub(rhs))
  var list: seq[Part] = @[]
  var bytes = 0
  var simple = ty.kind == TAgg and rhs.exprKind == OconstrC and parts(c, rhs, ty, list, bytes)
  for p in list:
    if not isScalar(p.ty): simple = false
  if simple:
    var vals: seq[Val] = @[]
    for p in list: vals.add convert(c, expr(c, p.value), p.ty)
    let d = place(c, lhs)
    at c, lhs
    if d.kind != VMem: return
    if bytes < int(ty.size): emit c, OpZero, addressReg(c, d), 0'i32, 0'i32, ty.size
    for i in 0 ..< list.len:
      store c, partPlace(d, list[i]), vals[i]
  else:
    let v = constructed(c, rhs)
    copyAgg c, place(c, lhs), v

const AlwaysRead = 7   ## `AlwaysAvail` of stringimpl.nim: the library copies so many characters of any long string

proc isFrom(c: Lower; n: Cursor; file: string): bool = posOf(c.m.prog, n).file.endsWith(file)

proc isNamed(c: Lower; f: FieldInfo; name: string): bool = c.m.prog.pool.symString(f.sym).startsWith(name)

proc emptiesMoved(c: Lower; n: Cursor): bool =
  ## The statement behind `n` stores into `data` of a `seq`. Then both are `=wasMoved`, and the buffer has another
  ## owner whose length still holds.
  var k = n
  skip k
  if not k.hasMore or k.stmtKind != AsgnS: return false     # `n` can be the last statement
  let lhs = unpar(sub(k))
  result = lhs.exprKind == DotC and second(lhs).kind == Symbol and
    c.m.prog.pool.symString(symId(second(lhs), c.m.prog.pool)).startsWith("data.")

proc lengthStored(c: var Lower; n: Cursor; d: Val; kind: LengthKind; t: Cursor) =
  ## Behind a store of the library into the length of a `seq` or of a long `string`: the room behind this length in
  ## the buffer is not in use, see `limit` in memory.nim. A store from any other file means nothing.
  if d.kind != VMem: return
  let fields = objectFields(c.m.layout, t)
  if kind == SeqLength:
    if fields.len != 2 or not isNamed(c, fields[0], "len.") or not isNamed(c, fields[1], "data.") or
        fields[1].offset != 8 or not isFrom(c, n, "/system/seqimpl.nim") or emptiesMoved(c, n): return
    let item = elemType(c.m.layout, fields[1].typ)
    if cursorIsNil(item): return
    let size = typeInfo(c.m.layout, item).size
    if size > 0 and size <= int(high(int32)): emit c, instr(OpLenStored, d.reg, 0'i32, int32(size), d.imm)
  elif kind == StringLength:
    if fields.len != 4 or not isNamed(c, fields[0], "fullLen.") or not isNamed(c, fields[3], "data.") or
        not isFrom(c, n, "/system/stringimpl.nim"): return
    emit c, instr(OpLenStored, d.reg, 0'i32, int32(fields[3].offset), d.imm, 1'u8, int16(AlwaysRead))

proc lengthOfPlace(c: Lower; lhs: Cursor; t: var Cursor): LengthKind =
  ## Of the place that was lowered last: the field itself, or what a pointer to it points to.
  result = NoLength
  if lhs.exprKind == DotC:
    result = c.length
    t = c.lengthOf
  elif lhs.exprKind == DerefC and sub(lhs).kind == Symbol:
    let known = c.lengths.getOrDefault(symId(sub(lhs), c.m.prog.pool), (NoLength, default(Cursor)))
    result = known[0]
    t = known[1]

proc assign(c: var Lower; n: Cursor) =
  let lhs = unpar(sub(n))
  let rhs = unpar(second(n))
  if isConstructor(rhs): assignObject c, lhs, rhs
  elif lhs.kind == Symbol:
    let d = symbol(c, lhs)
    if d.kind == VReg: store c, d, expr(c, rhs, d.reg)
    elif d.kind == VMem:
      if d.ty.kind == TAgg and rhs.exprKind == CallC: discard call(c, sub(rhs), d, Anywhere)
      elif d.ty.kind == TAgg and rhs.kind == StrLit: build c, d, rhs    # `char s[] = "..."` in a C file
      else:
        let v = expr(c, rhs)
        at c, n
        assignValue c, d, v
  else:
    let v = expr(c, rhs)
    let d = place(c, lhs)
    at c, lhs
    assignValue c, d, v
    var t = default(Cursor)
    let kind = lengthOfPlace(c, lhs, t)
    if kind != NoLength: lengthStored c, n, d, kind, t

proc keepOverflow(c: var Lower; n: Cursor) =
  let e = sub(n)
  let dest = second(n)
  var k = OvfAdd
  case e.exprKind
  of AddC: k = OvfAdd
  of SubC: k = OvfSub
  of MulC: k = OvfMul
  of DivC: k = OvfDiv
  of ModC: k = OvfMod
  else:   # the optimizer has replaced the operation by one that cannot overflow
    let v = expr(c, e)
    store c, place(c, dest), v
    emit c, OpConst, c.ovfReg, 0'i32, 0'i32
    return
  var a = sub(e)
  let t = tyOf(c.m, a)
  if t.kind notin {TInt, TUInt}:
    unsupported c, "overflow check of this type"
    return
  skip a
  let x = convert(c, expr(c, a), t)
  skip a
  let y = convert(c, expr(c, a), t)
  if isBad(x) or isBad(y): return
  let xr = inReg(c, x)
  let yr = inReg(c, y)
  at c, e
  let r = tmp(c)
  let size = if t.kind == TInt: t.size else: -t.size
  emit c, instr(OpOvf, r, xr, yr, int64(c.ovfReg), uint8(ord(k)), int16(size))
  store c, place(c, dest), regVal(r, t)

proc virtualGuard(c: Lower; cond: Cursor; last: var bool; flag: var SymId): bool =
  ## `(not (lab)? flag)` with a flag that only exists as a jump target.
  result = false
  if cond.exprKind == NotC:
    var k = sub(cond)
    last = k.stmtKind == LabS
    if last: skip k
    if k.kind == Symbol:
      flag = symId(k, c.m.prog.pool)
      result = c.vflags.contains(flag)

proc hasElse(n: Cursor): bool = n.hasMore and n.kind != DotToken

proc ite(c: var Lower; n: Cursor) =
  let cond = sub(n)
  var yes = cond
  skip yes
  var no = yes
  skip no
  var last = false
  var flag = SymId(0)
  if virtualGuard(c, cond, last, flag):
    stmt c, yes
    if last: here c, namedLabel(c, flag)
  elif isPlatformTest(cond):
    if platformHolds(cond): blockStmt c, yes
    elif hasElse(no): blockStmt c, no
  else:
    let otherwise = newLabel(c)
    let saved = c.next
    condJump c, cond, otherwise, false
    c.next = saved
    blockStmt c, yes
    if hasElse(no):
      let past = newLabel(c)
      emit c, OpJmp, past, 0'i32, 0'i32
      here c, otherwise
      blockStmt c, no
      here c, past
    else: here c, otherwise

proc oldIf(c: var Lower; n: Cursor) =
  let past = newLabel(c)
  var k = sub(n)
  while k.hasMore:
    if k.substructureKind == ElifU:
      let next = newLabel(c)
      let saved = c.next
      condJump c, sub(k), next, false
      c.next = saved
      blockStmt c, second(k)
      emit c, OpJmp, past, 0'i32, 0'i32
      here c, next
    else: blockStmt c, sub(k)
    skip k
  here c, past

proc loop(c: var Lower; body: Cursor; cond: Cursor; hasCond: bool) =
  ## `while (cond) body`; the end of a `(loop)` body is its `(continue)`.
  let start = newLabel(c)
  let past = newLabel(c)
  c.breaks.add past
  here c, start
  if hasCond:
    let saved = c.next
    condJump c, cond, past, false
    c.next = saved
  blockStmt c, body
  emit c, OpJmp, start, 0'i32, 0'i32
  here c, past
  discard c.breaks.pop()

proc continueStmt(c: var Lower; n: Cursor) =
  ## `(continue X)` is `if (!X) break;`, in front of the closing brace of the loop.
  let x = sub(n)
  if not x.hasMore or x.kind == DotToken or c.breaks.len == 0: return
  let again = newLabel(c)
  let saved = c.next
  condJump c, x, again, true
  c.next = saved
  goto c, c.breaks[c.breaks.len-1]
  here c, again

type
  CaseArm = object
    lo, hi: int64
    label: int32

proc caseValue(c: var Lower; n: Cursor; ty: Ty; ok: var bool): int64 =
  let v = convert(c, expr(c, n), ty)
  if v.kind != VImm: ok = false
  result = v.imm

proc caseArms(c: var Lower; ranges: Cursor; ty: Ty; label: int32; arms: var seq[CaseArm]; ok: var bool) =
  var r = sub(ranges)
  while r.hasMore:
    if r.substructureKind == RangeU:
      let lo = caseValue(c, sub(r), ty, ok)
      arms.add CaseArm(lo: lo, hi: caseValue(c, second(r), ty, ok), label: label)
    else:
      let x = caseValue(c, r, ty, ok)
      arms.add CaseArm(lo: x, hi: x, label: label)
    skip r

proc dispatch(c: var Lower; r: int32; ty: Ty; arms: seq[CaseArm]; otherwise: int32) =
  ## Goes to the label of the arm that holds the value.
  let signed = ty.kind == TInt
  var lo = high(int64)
  var hi = low(int64)
  var inOrder = true     # not for an unsigned range that ends above high(int64)
  for a in arms:
    lo = min(lo, a.lo)
    hi = max(hi, a.hi)
    if a.lo > a.hi: inOrder = false
  if arms.len >= 4 and inOrder and lo > -1000000'i64 and hi < 1000000'i64 and hi - lo < 2000'i64:
    var table: seq[int32] = @[]
    for _ in lo .. hi: table.add otherwise
    for a in arms:
      for x in a.lo .. a.hi: table[int(x - lo)] = a.label
    c.m.tables.add table
    emit c, OpSwitch, 0'i32, r, int32(c.m.tables.len - 1), lo
  else:
    for a in arms:
      if a.lo == a.hi: jumpImm c, IsEq, signed, r, a.lo, a.label
      else:
        let past = newLabel(c)
        jumpImm c, IsLt, signed, r, a.lo, past
        jumpImm c, IsLe, signed, r, a.hi, a.label
        here c, past
  emit c, OpJmp, otherwise, 0'i32, 0'i32

proc caseStmt(c: var Lower; n: Cursor) =
  let saved = c.next
  var k = sub(n)
  let v = expr(c, k)
  if isBad(v): return
  let ty = promote(v.ty)
  let r = inReg(c, convert(c, v, ty))
  skip k
  let past = newLabel(c)
  let otherwise = newLabel(c)
  var arms: seq[CaseArm] = @[]
  var labels: seq[int32] = @[]
  var ok = true
  var b = k
  while b.hasMore:
    let l = if b.substructureKind == ElseU: otherwise else: newLabel(c)
    labels.add l
    if b.substructureKind == OfU: caseArms c, sub(b), ty, l, arms, ok
    skip b
  if not ok:
    unsupported c, "case value"
    return
  dispatch c, r, ty, arms, otherwise
  c.next = saved
  c.breaks.add past
  var i = 0
  var elseSeen = false
  while k.hasMore:
    here c, labels[i]
    if k.substructureKind == ElseU:
      elseSeen = true
      blockStmt c, sub(k)
    else: blockStmt c, second(k)
    emit c, OpJmp, past, 0'i32, 0'i32
    inc i
    skip k
  if not elseSeen: here c, otherwise
  here c, past
  discard c.breaks.pop()

proc callEnds(c: var Lower) =
  if c.m.countsCalls: emit c, OpCount, -1'i32, -1'i32, -1'i32, int64(ord(ProcEnds))

proc returnStmt(c: var Lower; n: Cursor) =
  let x = sub(n)
  if not x.hasMore or x.kind == DotToken:
    callEnds c
    emit c, OpRet, 0'i32, -1'i32, 0'i32
    return
  let ty = c.p.sig.ret
  if ty.kind == TAgg:
    let y = unpar(x)
    if y.exprKind == CallC:
      discard call(c, sub(y), memVal(c.retReg, 0'i64, ty, ty.align), Anywhere)
      callEnds c
      emit c, OpRet, 0'i32, -1'i32, 0'i32
    else:
      let v = expr(c, y)
      if v.kind == VMem:
        let reg = addressReg(c, v)
        callEnds c
        emit c, instr(OpRetAgg, 0'i32, reg, c.retReg, ty.size, smallAlign(v), 0'i16)
      elif not isBad(v): unsupported c, "result value"
  else:
    let v = convert(c, expr(c, x), ty)
    at c, n
    if ty.kind == TVoid:
      callEnds c
      emit c, OpRet, 0'i32, -1'i32, 0'i32
    elif not isBad(v):
      let reg = inReg(c, v)
      if c.triesLock: emit c, OpLock, reg, 0'i32, 0'i32, int64(ord(LockTried))
      callEnds c
      emit c, OpRet, 0'i32, reg, 0'i32

proc simpleStmt(c: var Lower; n: Cursor) =
  ## Statements that declare nothing.
  let saved = c.next
  case n.stmtKind
  of CallS: discard call(c, sub(n), none(voidTy()), Anywhere)
  of InstrS: discard intrinsic(c, n, Anywhere)
  of AsgnS: assign c, n
  of KeepovfS: keepOverflow c, n
  of OnerrS:
    discard call(c, second(n), none(voidTy()), Anywhere)
    onError c, sub(n)
  of DiscardS: discard expr(c, sub(n))
  of RetS: returnStmt c, n
  of IfS: oldIf c, n
  of IteS: ite c, n
  of WhileS: loop c, second(n), sub(n), true
  of LoopS: loop c, sub(n), sub(n), false
  of ContinueS: continueStmt c, n
  of CaseS: caseStmt c, n
  of BreakS:
    if c.breaks.len > 0: goto c, c.breaks[c.breaks.len-1]
    else: unsupported c, "break outside of a loop and a case"
  of LabS: here c, namedLabel(c, symId(sub(n), c.m.prog.pool))
  of JmpS: goto c, namedLabel(c, symId(sub(n), c.m.prog.pool))
  of JtrueS:
    goto c, namedLabel(c, symId(lastChild(n), c.m.prog.pool))
  of EmitS: emitted c, n
  of TryS, RaiseS: unsupported c, "C++ exceptions"
  else: unsupported c, "statement " & tagName(c.m.prog.tags, resolvedTagId(n))
  c.next = saved

proc endsWithReturn(c: Lower; n: Cursor): bool =
  ## The body of an inlined proc: its last statement is the target of `return`.
  result = false
  if n.stmtKind != ScopeS: return
  if not sub(n).hasMore: return
  let last = lastChild(n)
  if last.stmtKind == LabS:
    result = c.m.prog.pool.symString(symId(sub(last), c.m.prog.pool)).startsWith("returnLabel`")

proc samePosition(a, b: Cursor): bool =
  let x = rawLineInfo(a)
  let y = rawLineInfo(b)
  result = not x.isValid or (x.line == y.line and x.col == y.col and int(x.file) == int(y.file))

proc noteInlined(c: var Lower; n, blockNode: Cursor) =
  ## The scope around such a body has the position of the call. The hooks at the end of a block have the position of the
  ## block, which is no call.
  if not c.isFirst and samePosition(n, blockNode): return
  var k = sub(n)
  while k.hasMore:
    if endsWithReturn(c, k):
      c.p.inlinedCalls.add InlinedCall(call: c.user, place: n, outer: c.inlined, site: NoSite, known: false)
      c.inlined = int32(c.p.inlinedCalls.len - 1)
      return
    skip k

proc stmts(c: var Lower; n: Cursor) =
  var k = sub(n)
  var first = true
  while k.hasMore:
    c.isFirst = first
    stmt c, k
    first = false
    skip k

proc stmt(c: var Lower; n: Cursor) =
  if n.kind == DotToken: return
  let user = c.user
  at c, n
  if c.start.isValid:
    var place = n
    if placeOfStatement(c.m, n, c.start, place):
      emit c, OpSeen, 0'i32, 0'i32, 0'i32, int64(c.m.seen.len)
      c.m.seen.add SeenStatement(node: place, ran: false)
  case n.stmtKind
  of StmtsS, AlwaysS: stmts c, n
  of ScopeS:
    let outer = c.inlined
    noteInlined c, n, user
    openBlock c
    stmts c, n
    closeBlock c
    c.inlined = outer
  of VarS:
    if hasPragma(second(n), StaticP): programVariable c, n
    else: variable c, n
  of GvarS, TvarS, ConstS: programVariable c, n
  of MflagS:
    let r = tmp(c)
    setLocal c, symId(sub(n), c.m.prog.pool), regVal(r, boolTy(c))
    emit c, OpConst, r, 0'i32, 0'i32
  of VflagS: c.vflags.incl symId(sub(n), c.m.prog.pool)
  else: simpleStmt c, n
  c.user = user
  c.nodeIdx = -1'i32

proc lend(c: var Lower; d: ParamDecl; reg: int32; ty: Ty; n: Cursor) =
  ## For `--exclusive`.
  if not c.m.mem.loans.on or ty.kind != TPtr or ty.cur.typeKind != PtrT: return
  if libraryPart(posOf(c.m.prog, c.node).file) >= 0: return
  let s = symId(d.name, c.m.prog.pool)
  let isVar = c.m.varParams.contains(c.m.prog.pool.symString(c.p.sym) & " " & c.m.prog.pool.symString(s))
  let isValue = not cursorIsNil(findPragma(d.pragmas, ConstrefP))
  if not (isVar or isValue): return
  let size = tyOf(c.m, sub(ty.cur)).size
  if size <= 0'i64 or size > int64(MaxLoan): return
  let name = newSite(c.m.mem, symName(c.m.prog, s), posOf(c.m.prog, n))
  emit c, instr(OpLend, reg, c.slot, int32(name), int64(size), uint8(ord(if isVar: VarLoan else: ValueLoan)))
  inc c.slot

proc parameters(c: var Lower; params: Cursor) =
  if params.kind != TagLit: return
  var k = sub(params)
  var i = 0'i32
  while k.hasMore:
    var one = k
    let d = takeParamDecl(one)
    let s = symId(d.name, c.m.prog.pool)
    if d.typ.typeKind == VarargsT:
      c.p.aggParams.add AggParam(reg: i, size: VariableArguments, align: 8'i32,
                                 site: newSite(c.m.mem, "va_list", posOf(c.m.prog, c.p.decl)))
      c.locals[s] = regVal(i, tyOf(c.m, c.m.layout.base.pointerType))
      return
    let ty = tyOf(c.m, d.typ)
    let tracked = isTracked(c.m, symName(c.m.prog, s), k)
    lend c, d, i, ty, k
    if ty.kind == TAgg:
      c.p.aggParams.add AggParam(reg: i, size: ty.size, align: ty.align,
                                 site: newSite(c.m.mem, symName(c.m.prog, s), posOf(c.m.prog, k)))
      c.locals[s] = memVal(i, 0'i64, ty, ty.align)
      if tracked: emit c, instr(OpTrack, i, 0'i32, 0'i32, 0'i64, 1'u8)
    elif c.taken.contains(s) or tracked:
      let v = memVal(c.slot, 0'i64, ty, ty.align)
      inc c.slot
      emit c, OpAlloc, v.reg, 0'i32, 0'i32, newVar(c, symName(c.m.prog, s), ty, ty.align, k)
      if tracked: emit c, OpTrack, v.reg, 0'i32, 0'i32
      store c, v, regVal(i, ty)
      c.locals[s] = v
    else: c.locals[s] = regVal(i, ty)
    when FusesProducts: c.types[s] = ty.cur
    inc i
    skip k

proc lockEvent*(m: Machine; name: string; decl: Cursor; event: var LockEvent): bool =
  ## The procs of the lock in the standard library. Its first field is a futex, so nothing else tells that it is one.
  if not name.endsWith("Sys") and name != "initSysLock" or
      not posOf(m.prog, decl).file.endsWith("/std/private/syslocks.nim"): return false
  result = true
  case name
  of "acquireSys": event = LockWanted
  of "tryAcquireSys": event = LockTried
  of "releaseSys": event = LockGiven
  of "initSysLock": event = LockGone
  else: result = false

proc comparesStrings(m: Machine; p: Proc): bool =
  ## The procs of the library behind `==`, `<` and `startsWith`. They compare the lengths first or many bytes at once,
  ## so the instructions alone do not tell what the program looks for.
  m.traced and p.sig.params.len >= 2 and p.name in ["equalStringsLong", "cmpStringPtrs", "startsWithImpl"] and
    posOf(m.prog, p.decl).file.endsWith("/std/system/stringimpl.nim")

proc countOp(m: Machine; p: Proc): CountOp =
  ## What `--costs` notes when the proc is called. `arcInc` and `arcDec` of the memory management are all that changes
  ## the count of a `ref` object, unless the program was compiled with a cycle collector.
  result = CallBegins
  if p.name notin ["arcInc", "arcDec", "arcDecOwned"]: return
  let file = posOf(m.prog, p.decl).file
  if file.endsWith("/std/system/arc.nim") or file.endsWith("/std/system/atomicarc.nim"):
    result = if p.name == "arcInc": CountUp else: CountDown
  elif file.endsWith("/std/system/ownedrefs.nim"): result = CountDownOwned
  elif p.name != "arcDecOwned" and file.contains("/std/system/"): result = CountUnknown

proc home(m: Machine; decl, body: Cursor): Cursor =
  ## Where the code of a proc begins that has no position of its own. The declaration of an instance of a generic has
  ## the position of the first call that needed it. That is no place in a proc of the library, and other
  ## calls use it too.
  result = decl
  if body.kind != DotToken:
    let info = rawLineInfo(body)
    if info.isValid and isLibFile(m, info.file): result = body

proc noteNoAlloc(m: Machine; p: Proc) =
  let symbol = m.prog.pool.symString(p.sym)
  if m.noAllocs.contains(symbol):
    m.noAllocs.excl symbol
    p.noAlloc = true
    inc m.noAllocRuns

proc prepare*(m: Machine; id: int32) =
  ## Makes the code of a proc.
  let p = m.procs[id]
  if m.noAllocs.len > 0: noteNoAlloc m, p
  var n = if m.prog.cBodies.len > 0: cBody(m.prog, p.sym) else: default(Cursor)
  let isC = not cursorIsNil(n)
  if not isC: n = p.decl
  let d = takeProcDecl(n)
  let start = home(m, p.decl, d.body)
  var c = newLower(m, p, start)
  c.isC = isC
  if m.notesLines: c.start = startOfBody(m, d.body)
  c.varCount = int32(p.sig.params.len)
  if m.mem.loans.on: c.varCount += c.varCount
  survey c, d.body
  layoutFrame c, p.sig.params.len + ord(p.sig.varargs)
  openBlock c
  parameters c, d.params
  if c.usesOvf: emit c, OpConst, c.ovfReg, 0'i32, 0'i32
  var event = LockWanted
  if lockEvent(m, p.name, p.decl, event):
    if event == LockTried: c.triesLock = true
    else: emit c, OpLock, 0'i32, 0'i32, 0'i32, int64(ord(event))
  let tested = typeToCheck(m, p)
  if tested >= 0: emit c, OpTestHooks, 0'i32, 0'i32, 0'i32, int64(tested)
  let law = lawToCheck(m, p)
  if law >= 0: emit c, OpTestLaws, 0'i32, 0'i32, 0'i32, int64(law)
  if m.contracts.on:
    case noteContract(m.contracts, m.prog.pool.symString(p.sym))
    of NoRole: discard
    of IsBroken: emit c, OpBroken, 0'i32, 0'i32, 0'i32
    of IsCompared: emit c, OpCompared, 0'i32, 0'i32, 0'i32
    of IsChosen:
      let yes = tempFor(c, p.sig.ret).reg
      emit c, OpConst, yes, 0'i32, 0'i32, 1'i64
      emit c, OpRet, 0'i32, yes, 0'i32
  if comparesStrings(m, p): emit c, instr(OpTraced, 0'i32, 0'i32, 1'i32, 0'i64, uint8(ord(OpNop)))
  if m.countsRefs:
    let op = countOp(m, p)
    emit c, OpCount, -1'i32, (if op == CallBegins: -1'i32 else: 0'i32), -1'i32, int64(ord(op))
  if m.countsCalls: emit c, OpCount, -1'i32, -1'i32, -1'i32, int64(ord(ProcBegins))
  if d.body.kind == DotToken: unsupported c, "proc without a body: " & p.name
  else: stmt c, d.body
  c.node = start
  c.user = start
  c.nodeIdx = -1'i32
  if p.sig.ret.kind == TVoid:
    callEnds c
    emit c, OpRet, 0'i32, -1'i32, 0'i32
  else: emit c, OpNoReturn, 0'i32, 0'i32, 0'i32
  finish c
  improve m, p

proc refuseEmit*(m: Machine; n: Cursor) =
  ## C code outside of the procs may declare anything, so the program does not start.
  let p = newProc(SymId(0), "the program", n, Sig(params: @[], ret: voidTy(), varargs: false))
  var c = newLower(m, p, n)
  layoutFrame c, 0
  openBlock c
  unsupported c, "emit at module level" & m.prog.emitProblem
  finish c
  m.pending.add p

proc topLevel*(m: Machine; list: seq[Cursor]; problem: string) =
  ## The statements outside of the procs. C runs them before `main`, in the order of the file.
  let p = newProc(SymId(0), "the statements outside of the procs", list[0],
                  Sig(params: @[], ret: voidTy(), varargs: false))
  var c = newLower(m, p, list[0])
  for n in list: survey c, n
  layoutFrame c, 0
  openBlock c
  if c.usesOvf: emit c, OpConst, c.ovfReg, 0'i32, 0'i32
  if problem.len > 0: unsupported c, problem
  else:
    for n in list: stmt c, n
  emit c, OpStop, 0'i32, 0'i32, 0'i32
  finish c
  m.pending.add p

proc paramName*(m: Machine; decl: Cursor; index: int): string =
  ## Of a parameter of a proc, "" if it has no such one.
  result = ""
  var n = decl
  let d = takeProcDecl(n)
  if d.params.kind != TagLit: return
  var k = sub(d.params)
  var i = 0
  while k.hasMore:
    if i == index:
      var one = k
      return symName(m.prog, symId(takeParamDecl(one).name, m.prog.pool))
    inc i
    skip k
