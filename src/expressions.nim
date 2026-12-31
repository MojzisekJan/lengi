## The code of expressions, calls and constructors, and of the initial values of globals.

import std / [tables, sets, strutils]
import "../compiler/src/lib" / intrinsics
import platform, values, memory, modules, layout, code, cnames, symbols, emitter, cfiles, arglists

proc initializer(m: Machine; g: GlobalVar; name: string; value: Cursor; readOnly: bool)

proc initGlobal*(m: Machine; s: SymId; g: GlobalVar) =
  ## Makes the code for the initial value and puts it into `m.pending`.
  let node = findDecl(m.prog, s)
  var n = node
  let d = takeVarDecl(n)
  if d.value.kind != DotToken: initializer m, g, symName(m.prog, s), d.value, node.stmtKind == ConstS

proc globalVar*(m: Machine; s: SymId): GlobalVar =
  ## The memory of a global or constant.
  result = m.globals.getOrDefault(s, GlobalVar(address: nilPointer(), ty: badTy()))
  if result.address.prov != NoAlloc: return
  result = newGlobal(m, s)
  if result.ty.kind == TBad: return
  m.globals[s] = result
  m.globalIds.add result.address
  initGlobal m, s, result

proc expr*(c: var Lower; n: Cursor; want = Anywhere): Val
proc place*(c: var Lower; n: Cursor): Val
proc build*(c: var Lower; dest: Val; n: Cursor)

proc second*(n: Cursor): Cursor =
  result = sub(n)
  skip result

proc unpar*(n: Cursor): Cursor =
  result = n
  while result.exprKind == ParC: result = sub(result)

proc typeHere(c: var Lower; sym, s: SymId; ty: Ty): Ty =
  ## The type of a variable in the module that uses it. `ty` is the one in the module that defines it, for a struct that
  ## is a type with other fields.
  result = ty
  if s != sym:
    let own = tyOf(c.m, varType(c.m.layout, findDecl(c.m.prog, sym), initTable[SymId, Cursor]()))
    if own.kind != TBad: result = own

proc global*(c: var Lower; sym: SymId): Val =
  if not hasDecl(c.m.prog, sym): return unsupported(c, "unknown symbol " & c.m.prog.pool.symString(sym))
  let s = definition(c.m, sym)
  let d = findDecl(c.m.prog, s)
  if d.stmtKind == ProcS:
    return addrConst(c, procAddress(c.m, procId(c.m, s)), tyOf(c.m, d))
  if d.symKind == EfldY:
    return convert(c, expr(c, second(d)), tyOf(c.m, enumBase(c.m.prog, s)))
  if d.stmtKind notin {GvarS, TvarS, VarS, ConstS}:
    return unsupported(c, "symbol " & c.m.prog.pool.symString(s))
  let cname = importName(c.m.prog, s)
  if cname == "environ":
    let ty = tyOf(c.m, varType(c.m.layout, d, initTable[SymId, Cursor]()))
    return memVal(addrConst(c, c.m.environ, ty).reg, 0'i64, ty, ty.align)
  if streamIndex(cname) >= 0:
    let ty = tyOf(c.m, varType(c.m.layout, d, initTable[SymId, Cursor]()))
    return memVal(addrConst(c, streamVariable(c.m, streamIndex(cname)), ty).reg, 0'i64, ty, ty.align)
  if cname.len > 0:
    var x = cConstant(cname)
    if x < 0'i64:
      let why = importedConstant(c.m.layout, d, x)
      if why.len > 0: return unsupported(c, "C variable " & cname & ": " & why)
    return immVal(x, tyOf(c.m, varType(c.m.layout, d, initTable[SymId, Cursor]())))
  if d.stmtKind == TvarS:
    let t = tyOf(c.m, varType(c.m.layout, d, initTable[SymId, Cursor]()))
    if t.kind == TBad: return unknownType(c, "type of " & symName(c.m.prog, s), t)
    let r = tmp(c)
    emit c, OpThreadVar, r, 0'i32, 0'i32, int64(threadVarIndex(c.m, s))
    let ty = typeHere(c, sym, s, t)
    return memVal(r, 0'i64, ty, ty.align)
  let g = globalVar(c.m, s)
  if g.ty.kind == TBad: return unknownType(c, "type of " & symName(c.m.prog, s), g.ty)
  let ty = typeHere(c, sym, s, g.ty)
  let a = addrConst(c, g.address, ty)
  result = memVal(a.reg, 0'i64, ty, ty.align)

proc symbol*(c: var Lower; n: Cursor): Val =
  let s = symId(n, c.m.prog.pool)
  result = c.locals.getOrDefault(s, none(voidTy()))
  if result.kind == VNone: result = global(c, s)

proc errvPlace*(c: var Lower): Val =
  if c.m.errv.prov == NoAlloc:
    c.m.errv = allocate(c.m.mem, 1, 1, Global, newSite(c.m.mem, "error flag", noPos()))
    discard fillBytes(c.m.mem, c.m.errv, 1, 0'u8)
  let t = boolTy(c)
  let a = addrConst(c, c.m.errv, t)
  result = memVal(a.reg, 0'i64, t, 1'i32)

proc elemTy(c: var Lower; t: Ty): Ty =
  if cursorIsNil(t.cur): badTy() else: tyOf(c.m, elemType(c.m.layout, t.cur))

proc pointee(c: var Lower; n: Cursor): Val =
  let p = expr(c, n)
  if isBad(p): return p
  let e = elemTy(c, p.ty)
  if e.kind == TBad: return unknownType(c, "dereference of an unknown type", e)
  result = memVal(inReg(c, p), 0'i64, e, e.align)
  c.isEnd = true

proc hasDistance(index, size: int64): bool =
  ## The element is not beyond all addresses. `OpIndex` reports the others.
  result = true
  {.keepOverflowFlag.}:
    discard index * size
    if overflowFlag(): result = false

type
  IndexUse* = enum
    Accessed, AddressTaken,
    BecomesPointer   ## in a cast to a pointer: an element that is an array gives its address, any other its value

proc index*(c: var Lower; n: Cursor; use: IndexUse): Val =
  ## (at Array I) and (pat Pointer I). The address of the element after the last one is legal.
  var base = if n.exprKind == AtC: place(c, sub(n)) else: expr(c, sub(n))
  if isBad(base): return base
  let e = elemTy(c, base.ty)
  if e.kind == TBad: return unknownType(c, "index into an unknown type", e)
  var len = -1
  if base.ty.kind == TPtr:
    let fromArray = unpar(sub(n)).exprKind == CastC and c.arrayAlign > 0'i32   # how C files write an array of length 1
    let align = if fromArray: c.arrayAlign else: e.align
    base = memVal(inReg(c, load(c, base)), 0'i64, base.ty, align)
  elif base.ty.kind == TAgg: len = arrayLen(c.m.layout, base.ty.cur)
  let align = min(e.align, base.align)
  let i = expr(c, second(n))
  at c, n
  c.isEnd = n.exprKind == PatC
  if isBad(i): return i
  if i.kind == VImm and (if len < 0: hasDistance(i.imm, e.size) else: i.imm >= 0'i64 and i.imm < int64(len)):
    return memVal(base.reg, base.imm + i.imm * e.size, e, align)
  let r = inReg(c, i)
  if len > 1:
    let onlyAddress = use == AddressTaken or use == BecomesPointer and arrayLen(c.m.layout, e.cur) >= 0
    emit c, instr(OpBound, 0'i32, r, 0'i32, int64(len), uint8(ord(onlyAddress)))
  let a = tmp(c)
  emit c, OpIndex, a, base.reg, r, e.size
  result = memVal(a, base.imm, e, align)

proc isChunk(c: Lower; t: Cursor): bool =
  ## `BaseChunk`, the header in front of the blocks of the real allocator.
  result = false
  if not cursorIsNil(t) and t.kind == Symbol:
    let s = c.m.prog.pool.symString(symId(t, c.m.prog.pool))
    result = s.startsWith("BaseChunk.") and s.contains(".sys")

proc chunkSize(c: var Lower; chunk: Val): Val =
  ## The size query of the allocator may be inlined anywhere. It masks the address of the block, which `pageOperand`
  ## removes, and reads the size of the chunk. That is the size of the block if it is small, otherwise the size plus
  ## the header. So the size of the block in the memory model is turned into this value.
  let sys = c.m.prog.pool.symString(symId(chunk.ty.cur, c.m.prog.pool)).substr("BaseChunk.0.".len)
  var sizes: array[2, int64] = [0'i64, 0'i64]
  let names = ["SmallChunk.0.", "BigChunk.0."]
  for i in 0 .. 1:
    let s = c.m.prog.pool.symId(names[i] & sys)
    if not hasDecl(c.m.prog, s): return unsupported(c, "allocator without " & names[i])
    sizes[i] = int64(typeInfo(c.m.layout, asTypeDecl(findDecl(c.m.prog, s)).body).size)
  let r = tmp(c)
  emit c, OpChunkSize, r, addressReg(c, chunk), int32(4096'i64 - sizes[0]), sizes[1]
  result = regVal(r, tyOf(c.m, c.m.layout.base.intType))

proc lengthKind(c: Lower; t: Cursor; field: SymId): LengthKind =
  ## Whether the field is `len` of a `seq` or `fullLen` of the block of a long `string`.
  result = NoLength
  if cursorIsNil(t) or t.kind != Symbol: return
  let s = c.m.prog.pool.symString(symId(t, c.m.prog.pool))
  let f = c.m.prog.pool.symString(field)
  if s.startsWith("seq.0.") and f.startsWith("len."): result = SeqLength
  elif s.startsWith("LongString.0.") and s.contains(".sys") and f.startsWith("fullLen."): result = StringLength

proc fieldPlace(obj: Val; t: Ty; offset: int64): Val =
  ## A packed object can be aligned itself while its fields are not.
  var align = min(t.align, obj.align)
  while offset mod int64(align) != 0'i64: align = align div 2'i32
  result = memVal(obj.reg, obj.imm + offset, t, align)

proc seekArray(c: var Lower; n: Cursor; isDecay: bool) =
  ## For `--array-bounds`: `n` becomes a pointer, by `addr` or, for an array in C, by a cast. If it is an array in an object
  ## or an element of one, `field` gives it the bounds. Those of an array of arrays are the outer ones, because programs
  ## use it as one long array.
  c.arrayNode = 0
  if not c.m.mem.parts.on: return
  var x = unpar(n)
  c.arrayLevels = 1
  while x.exprKind == AtC:
    x = unpar(sub(x))
    if isDecay: inc c.arrayLevels
  if x.exprKind == DotC: c.arrayNode = x.toUniqueId

proc isArray(c: var Lower; t: Cursor; levels: int): bool =
  var t = t
  for _ in 1 .. levels:
    if arrayLen(c.m.layout, t) < 0: return false
    t = elemType(c.m.layout, t)
  result = true

proc withBounds(c: var Lower; v, obj: Val; depth: int; f: FieldInfo): Val =
  ## The place `v` of the field with the bounds of its array.
  result = v
  var first, last = 0
  var isLast = false
  if not arrayBounds(c.m.layout, obj.ty.cur, depth, f, first, last, isLast): return
  let site = newSite(c.m.mem, symName(c.m.prog, f.sym), noPos())
  c.m.arrays.add ArrayField(before: int64(f.offset - first), size: int64(last - first),
                            rest: obj.ty.size - int64(first), isLast: isLast and c.isEnd, site: site)
  result.reg = tmp(c)
  result.imm = 0'i64
  emit c, OpArray, result.reg, v.reg, int32(c.m.arrays.len - 1), v.imm

proc field*(c: var Lower; n: Cursor): Val =
  ## (dot X F depth)
  let levels = if c.arrayNode != 0 and c.arrayNode == n.toUniqueId: c.arrayLevels else: 0
  if levels > 0: c.arrayNode = 0
  var k = sub(n)
  let obj = place(c, k)
  if isBad(obj): return obj
  at c, n
  skip k
  let f = symId(k, c.m.prog.pool)
  if isChunk(c, obj.ty.cur) and symName(c.m.prog, f) == "size": return chunkSize(c, obj)
  c.length = lengthKind(c, obj.ty.cur, f)
  c.lengthOf = obj.ty.cur
  skip k
  let depth = if k.hasMore and k.kind == IntLit: int(intVal(k)) else: 0
  var info = noField()
  if cursorIsNil(obj.ty.cur) or not findField(c.m.layout, obj.ty.cur, f, depth, info):
    return unknownType(c, "field " & symName(c.m.prog, f) & " of an unknown type", obj.ty)
  let t = tyOf(c.m, info.typ)
  if t.kind == TBad: return unknownType(c, "type of field " & symName(c.m.prog, f), t)
  if obj.kind != VMem: return unsupported(c, "field of a value that is not in memory")
  if info.bitWidth > 0: result = bitsVal(obj, t, info)
  else: result = fieldPlace(obj, t, int64(info.offset))
  if levels > 0 and isArray(c, info.typ, levels): result = withBounds(c, result, obj, depth, info)
  if c.isEnd and c.m.mem.parts.on:
    for f in objectFields(c.m.layout, obj.ty.cur):
      if depth > 0 or f.offset > info.offset: c.isEnd = false

proc place*(c: var Lower; n: Cursor): Val =
  ## Where a value is. For an lvalue its variable, otherwise the value itself.
  at c, n
  case n.exprKind
  of DerefC: result = pointee(c, sub(n))
  of AtC, PatC: result = index(c, n, Accessed)
  of DotC: result = field(c, n)
  of ParC: result = place(c, sub(n))
  of BaseobjC:
    var k = sub(n)
    let t = tyOf(c.m, k)
    skip k
    skip k
    result = place(c, k)
    if not isBad(result): result.ty = t
  of ErrvC: result = errvPlace(c)
  of OvfC: result = regVal(c.ovfReg, boolTy(c))
  else:
    if n.kind == Symbol: result = symbol(c, n)
    else: result = expr(c, n)
    c.isEnd = true

proc isProcSymbol(c: Lower; n: Cursor): bool =
  result = false
  if n.kind == Symbol:
    let s = symId(n, c.m.prog.pool)
    result = not c.locals.hasKey(s) and hasDecl(c.m.prog, s) and findDecl(c.m.prog, s).stmtKind == ProcS

proc addressOf(c: var Lower; n: Cursor; want: int32): Val =
  let x = unpar(sub(n))
  if isProcSymbol(c, x): return symbol(c, x)
  at c, x
  seekArray c, x, false
  let v = if x.exprKind in {AtC, PatC}: index(c, x, AddressTaken) else: place(c, x)
  if isBad(v): return v
  if v.kind != VMem or cursorIsNil(v.ty.cur): return unsupported(c, "address of a value")
  let t = tyOf(c.m, pointerTo(c.m.layout, v.ty.cur))
  result = regVal(addressReg(c, v, want), t)

proc floatArith(c: var Lower; n: Cursor; a, b: Val; ct: Ty; want: int32): Val =
  var f = FEq
  case n.exprKind
  of AddC: f = FAdd
  of SubC: f = FSub
  of MulC: f = FMul
  of DivC: f = FDiv
  else: return unsupported(c, "float operation")
  let x = inReg(c, convert(c, a, ct))
  let y = inReg(c, convert(c, b, ct))
  result = regVal(target(c, want), ct)
  emitFloat c, f, result.reg, x, y, ct.size

proc withoutBounds(c: var Lower; r: int32): int32 =
  ## The pointer for a subtraction: two in one object can have the bounds of different arrays.
  if not c.m.mem.parts.on: return r
  result = tmp(c)
  emit c, OpObject, result, r, 0'i32, high(int64)

proc pointerArith(c: var Lower; n: Cursor; a, b: Val; t: Ty; want: int32): Val =
  ## As in C the number counts elements, not bytes. A `void` has size 1 for GCC, an empty struct has size 0.
  let base = if a.ty.kind == TPtr: a else: b
  let e = elemTy(c, base.ty)
  if e.kind in {TBad, TFlex} or n.exprKind == SubC and a.ty.kind != TPtr:
    return unsupported(c, "arithmetic on this pointer")
  let size = if e.kind == TVoid: 1'i64 else: e.size
  if a.ty.kind == TPtr and b.ty.kind == TPtr:
    if n.exprKind == AddC: return unsupported(c, "sum of two pointers")
    if size == 0'i64: return unsupported(c, "difference of two pointers to a type of size 0")
    let x = withoutBounds(c, inReg(c, a))
    let y = withoutBounds(c, inReg(c, b))
    result = regVal(tmp(c), plain(TInt, 8))
    emit c, instr(OpSub, result.reg, x, y, 0'i64, 8'u8)
    if size > 1'i64: emit c, instr(OpDivSI, result.reg, result.reg, 0'i32, size, 8'u8)
  else:
    let i = convert(c, (if a.ty.kind == TPtr: b else: a), plain(TInt, 8))
    let p = inReg(c, base)
    let step = if n.exprKind == SubC: -size else: size
    if i.kind == VImm and hasDistance(i.imm, step):
      result = regVal(tmp(c), base.ty)
      emit c, OpLea, result.reg, p, 0'i32, i.imm * step
    else:
      let x = inReg(c, i)
      result = regVal(tmp(c), base.ty)
      emit c, OpIndex, result.reg, p, x, step
  result = convert(c, result, t, want)

type
  Product = object
    ok, negated: bool
    a, b: Cursor         ## the factors
    ty: Ty

proc isLiteral(n: Cursor): bool = n.kind in {IntLit, UIntLit, FloatLit} or n.exprKind == SufC

proc floatType(c: var Lower; n: Cursor): Ty =
  ## Of an expression, the kind is TBad if it is no float.
  let t = typeOf(c.m.layout, n, c.types)
  result = if cursorIsNil(t): badTy() else: tyOf(c.m, t)
  if result.kind != TFloat: result = badTy()

proc productOf(c: var Lower; n: Cursor): Product =
  ## The operand of a sum if clang sees a product in it: also behind a minus, but not behind a change of the type.
  result = Product(ok: false, negated: false, a: n, b: n, ty: badTy())
  var x = unpar(n)
  if x.exprKind == NegC:
    let t = floatType(c, x)
    x = unpar(second(x))
    if t.kind == TBad or floatType(c, x).size != t.size: return
    result.negated = true
  if x.exprKind != MulC: return
  result.ty = floatType(c, x)
  result.a = second(x)
  result.b = result.a
  skip result.b
  let a = floatType(c, result.a)
  let b = floatType(c, result.b)
  result.ok = result.ty.kind == TFloat and a.size == result.ty.size and b.size == result.ty.size and
    not (isLiteral(result.a) and isLiteral(result.b))

proc fusedSum(c: var Lower; n: Cursor; want: int32): Val =
  ## A sum or difference with a product in it, for which clang uses one instruction. VNone if it is something else.
  let t = tyOf(c.m, sub(n))
  result = none(t)
  if t.kind != TFloat: return
  let left = second(n)
  var right = left
  skip right
  var p = productOf(c, left)
  let isLeft = p.ok
  if not isLeft: p = productOf(c, right)
  let other = floatType(c, (if isLeft: right else: left))
  if not p.ok or other.kind == TBad or other.size > p.ty.size: return
  var z = none(t)
  if not isLeft: z = expr(c, left)
  let a = expr(c, p.a)
  let b = expr(c, p.b)
  if isLeft: z = expr(c, right)
  at c, n
  for v in [a, b, z]:
    if isBad(v): return v
  let x = inReg(c, a)
  let y = inReg(c, b)
  let sum = inReg(c, convert(c, z, p.ty))
  var signs = if p.negated: 1'u8 else: 0'u8
  if n.exprKind == SubC: signs = signs xor (if isLeft: 2'u8 else: 1'u8)
  let r = target(c, want)
  emit c, instr(OpFuse, r, x, y, int64(sum), signs, int16(p.ty.size))
  result = convert(c, regVal(r, p.ty), t, want)

proc forUnsigned(op: Op): Op =
  case op
  of OpShrS: OpShrU
  of OpDivS: OpDivU
  of OpModS: OpModU
  else: op

proc emitIntegerOp(c: var Lower; op: Op; a, b: Val; ty: Ty; want: int32): Val =
  ## Both operands are converted. A constant goes into the instruction, for that it has to be the second operand.
  let checked = if c.isC and op in {OpDivS, OpModS}: int16(ty.size) else: 0'i16
  var x = a
  var y = b
  if x.kind == VImm and op in {OpAdd, OpMul, OpAnd, OpOr, OpXor}:
    x = b
    y = a
  let xr = inReg(c, x)
  if y.kind == VImm:
    result = regVal(target(c, want), ty)
    emit c, instr(withNumber(op), result.reg, xr, 0'i32, y.imm, uint8(ty.size), checked)
  else:
    let yr = inReg(c, y)
    result = regVal(target(c, want), ty)
    emit c, instr(op, result.reg, xr, yr, 0'i64, uint8(ty.size), checked)

proc arith(c: var Lower; n: Cursor; signedOp: Op; want: int32): Val =
  ## Integers: the operation has 64 bits, the result is cut to the C type of the operation.
  when FusesProducts:
    if n.exprKind in {AddC, SubC}:
      result = fusedSum(c, n, want)
      if result.kind != VNone: return
  var k = sub(n)
  let t = tyOf(c.m, k)
  skip k
  let a = expr(c, k)
  skip k
  let b = expr(c, k)
  at c, n
  if isBad(a): return a
  if isBad(b): return b
  if t.kind == TBad or not isScalar(a.ty) or not isScalar(b.ty): return unsupported(c, "arithmetic on this type")
  if n.exprKind in {AddC, SubC} and (a.ty.kind == TPtr or b.ty.kind == TPtr):
    return pointerArith(c, n, a, b, t, want)
  let isShift = signedOp in {OpShl, OpShrS}
  let ct = if isShift: promote(a.ty) else: usual(a.ty, b.ty)
  if ct.kind == TFloat:
    return convert(c, floatArith(c, n, a, b, ct, want), t, want)
  let op = if ct.kind == TInt: signedOp else: forUnsigned(signedOp)
  let x = convert(c, a, ct)
  let y = convert(c, b, (if isShift: promote(b.ty) else: ct))
  result = emitIntegerOp(c, op, x, y, ct, want)
  if op in {OpAdd, OpSub, OpMul, OpShl, OpDivS} and ct.size < 8'i64:   # the smallest integer div -1 wraps too
    if t.kind in {TInt, TUInt} and t.size <= ct.size: result.ty = t
    wrap c, result.reg, result.ty
  result = convert(c, result, t, want)

proc unary(c: var Lower; n: Cursor; op: Op; want: int32): Val =
  var k = sub(n)
  let t = tyOf(c.m, k)
  skip k
  let a = expr(c, k)
  at c, n
  if isBad(a): return a
  if t.kind == TBad or not isScalar(a.ty): return unsupported(c, "arithmetic on this type")
  let ct = promote(a.ty)
  if ct.kind == TFloat and op != OpNeg: return unsupported(c, "float operation")
  let x = inReg(c, convert(c, a, ct))
  result = regVal(target(c, want), ct)
  if ct.kind == TFloat: emitFloat c, FNeg, result.reg, x, x, ct.size
  else:
    emit c, op, result.reg, x, 0'i32
    wrap c, result.reg, ct
  result = convert(c, result, t, want)

type
  Compare = object
    ## Two operands of a comparison in their common type.
    ok: bool
    a, b: Val
    ct: Ty

proc comparands(c: var Lower; n: Cursor): Compare =
  let a = expr(c, sub(n))
  let b = expr(c, second(n))
  at c, n
  result = Compare(ok: false, a: a, b: b, ct: badTy())
  if isBad(a) or isBad(b): return
  if not isScalar(a.ty) or not isScalar(b.ty):
    unsupported c, "comparison of aggregates"
    return
  result.ct = usual(a.ty, b.ty)
  result.a = convert(c, a, result.ct)
  result.b = convert(c, b, result.ct)
  result.ok = true

proc floatCompare(n: Cursor): FloatOp =
  case n.exprKind
  of EqC: result = FEq
  of NeqC: result = FNe
  of LtC: result = FLt
  else: result = FLe

proc compare(c: var Lower; n: Cursor; want: int32): Val =
  let x = comparands(c, n)
  if not x.ok: return none(badTy())
  let ra = inReg(c, x.a)
  let rb = inReg(c, x.b)
  result = regVal(target(c, want), boolTy(c))
  if x.ct.kind == TFloat:
    emitFloat c, floatCompare(n), result.reg, ra, rb, x.ct.size
  else:
    let signed = x.ct.kind == TInt
    var op = OpSetEq
    case n.exprKind
    of EqC: op = OpSetEq
    of NeqC: op = OpSetNe
    of LtC: op = if signed: OpSetLtS else: OpSetLtU
    else: op = if signed: OpSetLeS else: OpSetLeU
    emit c, op, result.reg, ra, rb

type
  Cond* = enum
    IsEq, IsNe, IsLt, IsLe, IsGt, IsGe

proc jumpImm*(c: var Lower; k: Cond; signed: bool; r: int32; imm: int64; l: int32) =
  var op = OpJEqI
  case k
  of IsEq: op = OpJEqI
  of IsNe: op = OpJNeI
  of IsLt: op = if signed: OpJLtSI else: OpJLtUI
  of IsLe: op = if signed: OpJLeSI else: OpJLeUI
  of IsGt: op = if signed: OpJGtSI else: OpJGtUI
  of IsGe: op = if signed: OpJGeSI else: OpJGeUI
  emit c, op, l, r, 0'i32, imm

proc jumpRegs(c: var Lower; k: Cond; signed: bool; a, b, l: int32) =
  case k
  of IsEq: emit c, OpJEq, l, a, b
  of IsNe: emit c, OpJNe, l, a, b
  of IsLt: emit c, (if signed: OpJLtS else: OpJLtU), l, a, b
  of IsLe: emit c, (if signed: OpJLeS else: OpJLeU), l, a, b
  of IsGt: emit c, (if signed: OpJLtS else: OpJLtU), l, b, a
  of IsGe: emit c, (if signed: OpJLeS else: OpJLeU), l, b, a

proc condOf(n: Cursor; on: bool): Cond =
  case n.exprKind
  of EqC: result = if on: IsEq else: IsNe
  of NeqC: result = if on: IsNe else: IsEq
  of LtC: result = if on: IsLt else: IsGe
  else: result = if on: IsLe else: IsGt

proc mirrored(k: Cond): Cond =
  ## `a k b` is `b mirrored(k) a`.
  case k
  of IsLt: IsGt
  of IsLe: IsGe
  of IsGt: IsLt
  of IsGe: IsLe
  else: k

proc jumpCompare(c: var Lower; n: Cursor; l: int32; on: bool) =
  let x = comparands(c, n)
  if not x.ok: return
  if x.ct.kind == TFloat:   # `not (a < b)` is not `b <= a` here
    let ra = inReg(c, x.a)
    let rb = inReg(c, x.b)
    let r = tmp(c)
    emitFloat c, floatCompare(n), r, ra, rb, x.ct.size
    emit c, (if on: OpJTrue else: OpJFalse), l, r, 0'i32
  else:
    let k = condOf(n, on)
    if x.a.kind == VImm and x.b.kind != VImm:
      jumpImm c, mirrored(k), x.ct.kind == TInt, x.b.reg, x.a.imm, l
      return
    let ra = inReg(c, x.a)
    if x.b.kind == VImm: jumpImm c, k, x.ct.kind == TInt, ra, x.b.imm, l
    else: jumpRegs c, k, x.ct.kind == TInt, ra, x.b.reg, l

proc condJump*(c: var Lower; n: Cursor; l: int32; on: bool) =
  ## Goes to `l` when `n` has the value `on`, otherwise on to the next instruction.
  at c, n
  case n.exprKind
  of NotC: condJump c, sub(n), l, not on
  of ParC: condJump c, sub(n), l, on
  of AndC, OrC:
    if (n.exprKind == OrC) == on:
      condJump c, sub(n), l, on
      condJump c, second(n), l, on
    else:
      let past = newLabel(c)
      condJump c, sub(n), past, not on
      condJump c, second(n), l, on
      here c, past
  of EqC, NeqC, LtC, LeC: jumpCompare c, n, l, on
  else:
    let v = convert(c, expr(c, n), boolTy(c))
    if isBad(v): return
    let r = inReg(c, v)
    emit c, (if on: OpJTrue else: OpJFalse), l, r, 0'i32

proc shortCircuit(c: var Lower; n: Cursor): Val =
  let r = tmp(c)
  let no = newLabel(c)
  let done = newLabel(c)
  condJump c, n, no, false
  emit c, OpConst, r, 0'i32, 0'i32, 1'i64
  emit c, OpJmp, done, 0'i32, 0'i32
  here c, no
  emit c, OpConst, r, 0'i32, 0'i32, 0'i64
  here c, done
  result = regVal(r, boolTy(c))

proc suffixed(c: var Lower; n: Cursor): Val =
  let x = sub(n)
  result = expr(c, x)
  if x.kind != StrLit:
    let name = strVal(second(n), c.m.prog.pool)
    result = convert(c, result, tyOf(c.m, suffixType(c.m.layout, name)))

proc isPart(n: Cursor): bool =
  ## A field or an element.
  var k = n
  while k.exprKind in {ParC, BaseobjC}:
    if k.exprKind == ParC: k = sub(k)
    else:
      k = second(k)
      skip k
  result = k.exprKind in {DotC, AtC}

proc argument*(c: var Lower; n: Cursor; ty: Ty; r: int32) =
  ## Evaluates into register `r`; for an aggregate its address, the callee makes the copy if it needs one. It reads with
  ## the alignment of the type, which a field of a packed object may not have.
  var v = expr(c, n, r)
  if v.kind == VMem and v.ty.kind == TAgg and v.align < v.ty.align and isPart(n):
    let aligned = tempFor(c, v.ty)
    copyAgg c, aligned, v
    v = aligned
  if v.kind == VMem: discard addressReg(c, v, r)
  elif not isBad(v): moveTo c, convert(c, v, ty, r), r

proc varargTy(t: Ty): Ty =
  if t.kind == TFloat: plain(TFloat, 8) else: promote(t)

proc argKind(c: Lower; n: Cursor; v: Val): ArgKind =
  ## Of a variable argument. In C code `(par` marks a struct, see `writeAddress` in ctoleng.nim.
  let t = varargTy(v.ty)
  result = AnyArg
  if c.isC and n.exprKind == ParC: result = StructArg
  elif t.kind == TFloat: result = FloatArg
  elif t.kind == TPtr: result = PointerArg
  elif t.kind in {TInt, TUInt, TBool}:
    if t.size == 8'i64: result = LongArg
    elif t.size == 4'i64: result = if v.kind == VImm and v.imm == 0'i64: ZeroArg else: IntArg

proc arguments(c: var Lower; args: Cursor; sig: Sig; base: int32): int16 {.discardable.} =
  ## The result is the number of the list of kinds, 0 for a call without variable arguments.
  var a = args
  var i = 0
  var kinds = ""
  while a.hasMore:
    if i < sig.params.len:
      argument c, a, sig.params[i], base + int32(i)
    else:
      while kinds.len < i: kinds.add char(ord(AnyArg))
      let v = expr(c, a, base + int32(i))
      kinds.add char(ord(argKind(c, a, v)))
      if v.kind == VMem: unsupported c, "aggregate as a variable argument"
      elif not isBad(v): moveTo c, convert(c, v, varargTy(v.ty)), base + int32(i)
    inc i
    skip a
  result = if kinds.len > 0: idOf(c.m.args, kinds) else: 0'i16

proc count(n: Cursor): int =
  result = 0
  var k = n
  while k.hasMore:
    inc result
    skip k

proc signatureOf(c: var Lower; ty: Ty; sig: var Sig): bool =
  result = false
  if not cursorIsNil(ty.cur):
    var t = resolve(c.m.layout, ty.cur)
    if not cursorIsNil(t) and t.typeKind == LengType.PtrT: t = resolve(c.m.layout, sub(t))
    if not cursorIsNil(t) and (t.typeKind == ProctypeT or t.stmtKind == ProcS):
      sig = parseSig(c.m, t)
      result = true

proc wrongImport(m: Machine; s: SymId; sig: Sig): string =
  ## Whether the `importc` declaration `s` fits to the C function of the program behind it.
  result = ""
  if m.prog.cBodies.len > 0 and not m.prog.cBodies.hasKey(s) and m.prog.cBodies.hasKey(definition(m, s)):
    result = checkSignature(parseSig(m, findDecl(m.prog, s)), sig)

proc problemWith(sig: Sig; n: int): string =
  result = ""
  if sig.ret.kind == TBad: result = "result type of the called proc"
  for t in sig.params:
    if t.kind in {TBad, TFlex, TVoid}: result = "parameter type of the called proc"
  if n < sig.params.len or (n > sig.params.len and not sig.varargs): result = "call with a wrong number of arguments"

proc resultReg(ret: Ty; want, base: int32): int32 =
  ## Where the result of a call goes, -1 when it is no scalar.
  if not isScalar(ret): -1'i32 elif want >= 0'i32: want else: base

proc dropArguments(c: var Lower; base, res: int32) =
  ## After a call the registers from `base` are free again, except for the first one if it holds the result.
  c.next = if res == base: base + 1'i32 else: base

proc emitCall(c: var Lower; id, fnReg: int32; sig: Sig; base, res: int32; n: int; kinds = 0'i16) =
  if id < 0'i32:
    var own = sig
    own.kinds = int32(kinds)
    c.m.sigs.add own
    emit c, instr(OpCallPtr, fnReg, base, res, int64(c.m.sigs.len - 1), 0'u8, int16(n))
    if res >= 0'i32: wrap c, res, sig.ret      # it may be a C function
  elif c.m.procs[id].kind == InnerHeapProc:
    unsupported c, "the proc " & c.m.procs[id].name & " inside the default allocator, compile the program with -d:useMimalloc"
  elif c.m.procs[id].kind != ExternProc: emit c, instr(OpCall, id, base, res, int64(n), 0'u8, kinds)
  elif c.m.procs[id].fn < 0'i32 or (sig.ret.kind == TAgg) != returnsStruct(c.m.procs[id].fn):
    unsupported c, "C function " & c.m.procs[id].name & whyMissing(c.m.prog, c.m.procs[id].name)
  else:
    emit c, instr(OpExtern, c.m.procs[id].fn, base, res, int64(n), 0'u8, kinds)
    if res >= 0'i32: wrap c, res, sig.ret

proc call*(c: var Lower; callee: Cursor; dest: Val; want: int32): Val =
  ## `callee` is followed by the arguments. An aggregate result goes to `dest`, or to a new temporary.
  let node = c.node
  var args = callee
  skip args
  let n = count(args)
  var id = -1'i32
  var fnReg = -1'i32
  var sig = Sig(params: @[], ret: voidTy(), varargs: false)
  if isProcSymbol(c, callee):
    let s = symId(callee, c.m.prog.pool)
    id = procId(c.m, s)
    sig = c.m.procs[id].sig
    let problem = wrongImport(c.m, s, sig)
    if problem.len > 0:
      c.m.messages.add c.m.procs[id].name & " is declared with other types than in its C file: " & problem
      emit c, OpUnsupported, 1'i32, 0'i32, 0'i32, int64(c.m.messages.len - 1)
      return none(badTy())
  else:
    let fn = expr(c, callee)
    if isBad(fn): return fn
    if not signatureOf(c, fn.ty, sig): return unsupported(c, "call through a value that is no proc pointer")
    fnReg = inReg(c, fn)
  let problem = problemWith(sig, n)
  if problem.len > 0: return unsupported(c, problem)
  var into = dest
  if sig.ret.kind == TAgg and dest.kind != VMem: into = tempFor(c, sig.ret)
  let base = reserve(c, n + 1)
  let kinds = arguments(c, args, sig, base)
  if sig.ret.kind == TAgg: discard addressReg(c, into, base + int32(n))
  at c, node
  let res = resultReg(sig.ret, want, base)
  emitCall c, id, fnReg, sig, base, res, n, kinds
  dropArguments c, base, res
  if sig.ret.kind == TAgg:
    result = into
    result.ty = sig.ret
  elif res >= 0'i32: result = regVal(res, sig.ret)
  else: result = none(sig.ret)

proc intrinsicOf(c: Lower; s: SymId): IntrinsicOp =
  result = NoIntrinsicOp
  if not hasDecl(c.m.prog, s) or findDecl(c.m.prog, s).symKind == EfldY: return
  let pragmas = pragmasOf(findDecl(c.m.prog, s))
  let p = findPragma(pragmas, IntrinsicP)
  if not cursorIsNil(p): result = intrinsicOpByName(strVal(sub(p), c.m.prog.pool), icPortable)

proc location(c: var Lower; n: Cursor; ty: var Ty): int32 =
  ## The address of an operand of a block operation.
  let x = if n.exprKind in {AddrC, HaddrC}: unpar(sub(n)) else: n
  seekArray c, x, false
  let v = place(c, x)
  ty = v.ty
  if v.kind == VMem: result = addressReg(c, v)
  else:
    unsupported c, "block operation on a register"
    result = 0'i32

proc blockOp(c: var Lower; op: IntrinsicOp; args: Cursor; want: int32): Val =
  var a = args
  var ty = badTy()
  var other = badTy()
  let dest = location(c, a, ty)
  skip a
  var src = 0'i32
  if op != ZeroMemOp:
    src = location(c, a, other)
    skip a
  let u64 = plain(TUInt, 8)
  let size = if a.hasMore: convert(c, expr(c, a), u64) else: immVal(ty.size, u64)
  if isBad(size): return size
  result = none(voidTy())
  if size.kind == VImm and op == ZeroMemOp: emit c, OpZero, dest, 0'i32, 0'i32, size.imm
  elif size.kind == VImm and op == CopyMemOp: emit c, OpCopy, dest, src, 0'i32, size.imm
  else:
    let base = reserve(c, 3)
    moveTo c, regVal(dest, u64), base
    if op == ZeroMemOp: moveTo c, immVal(0'i64, u64), base + 1'i32
    else: moveTo c, regVal(src, u64), base + 1'i32
    moveTo c, size, base + 2'i32
    var res = -1'i32
    let name = case op
               of ZeroMemOp: "memset"
               of CopyMemOp: "memcpy"
               else: "memcmp"
    if op == CmpMemOp:
      res = target(c, want)
      result = regVal(res, plain(TInt, 4))
    emit c, OpExtern, externId(name), base, res, 3'i64
    if res >= 0'i32: wrap c, res, result.ty

proc intrinsic*(c: var Lower; n: Cursor; want: int32): Val =
  let callee = sub(n)
  let s = symId(callee, c.m.prog.pool)
  let op = intrinsicOf(c, s)
  if op == NoIntrinsicOp: return unsupported(c, "instruction " & symName(c.m.prog, s))
  var args = callee
  skip args
  let sig = c.m.procs[procId(c.m, s)].sig
  if op == VolatileLoadOp: return load(c, pointee(c, args), want)
  if op == VolatileStoreOp:
    var value = args
    skip value
    let v = expr(c, value)
    store c, pointee(c, args), v
    return none(voidTy())
  if op in {ZeroMemOp, CopyMemOp, CmpMemOp}: return blockOp(c, op, args, want)
  let num = count(args)
  if problemWith(sig, num).len > 0: return unsupported(c, "instruction " & symName(c.m.prog, s))
  var width = 0'i64
  if sig.params.len > 0:
    let t = sig.params[0]
    width = if t.kind == TPtr: elemTy(c, t).size else: t.size
  let base = reserve(c, num + 1)
  arguments c, args, sig, base
  at c, n
  let res = resultReg(sig.ret, want, base)
  emit c, instr(OpIntrinsic, int32(ord(op)), base, res, int64(num), 0'u8, int16(width))
  dropArguments c, base, res
  result = none(sig.ret)
  if res >= 0'i32:
    wrap c, res, sig.ret
    result = regVal(res, sig.ret)

proc isConstructor*(n: Cursor): bool = n.exprKind in {OconstrC, AconstrC}

type
  Part* = object
    ## One value of an object constructor and the field it is for.
    info: FieldInfo
    ty*: Ty
    value*: Cursor

proc partPlace*(dest: Val; p: Part): Val =
  if p.info.bitWidth > 0: bitsVal(dest, p.ty, p.info)
  else: fieldPlace(dest, p.ty, int64(p.info.offset))

proc parts*(c: var Lower; n: Cursor; ty: Ty; dest: var seq[Part]; bytes: var int): bool =
  ## False when a field was not found. `bytes` is what the values cover, less than the size if there is padding.
  var k = sub(n)
  skip k
  bytes = 0
  while k.hasMore:
    if k.substructureKind == KvU:
      var kv = sub(k)
      let f = symId(kv, c.m.prog.pool)
      skip kv
      let value = kv
      skip kv
      let depth = if kv.hasMore and kv.kind == IntLit: int(intVal(kv)) else: 0
      var info = noField()
      if not findField(c.m.layout, ty.cur, f, depth, info): return false
      dest.add Part(info: info, ty: tyOf(c.m, info.typ), value: value)
    elif k.exprKind == OconstrC:   # the parent
      dest.add Part(info: noField(), ty: tyOf(c.m, sub(k)), value: k)
    elif dest.len == 0:   # C takes the first value without a name for the first scalar, the pointer to the methods
      dest.add Part(info: noField(), ty: plain(TPtr, 8), value: k)
    else: return false
    if dest[dest.len-1].info.bitWidth == 0: bytes += int(dest[dest.len-1].ty.size)
    skip k
  result = true

proc buildObject(c: var Lower; dest: Val; n: Cursor) =
  var list: seq[Part] = @[]
  var bytes = 0
  if not parts(c, n, dest.ty, list, bytes):
    unsupported c, "object constructor"
    return
  if bytes < int(dest.ty.size): emit c, OpZero, addressReg(c, dest), 0'i32, 0'i32, dest.ty.size
  for p in list:
    build c, partPlace(dest, p), p.value

proc buildArray(c: var Lower; dest: Val; n: Cursor) =
  let e = elemTy(c, dest.ty)
  if e.kind == TBad:
    unsupported c, "array constructor"
    return
  var k = sub(n)
  skip k
  var len = 0      # without the gaps
  var i = k
  while i.hasMore:
    if i.substructureKind != KvU: inc len
    skip i
  if dest.ty.kind == TAgg and len * int(e.size) < int(dest.ty.size):
    emit c, OpZero, addressReg(c, dest), 0'i32, 0'i32, dest.ty.size
  var off = dest.imm
  while k.hasMore:
    if k.substructureKind == KvU: off += intVal(sub(k)) * e.size      # a gap, from ctoleng.nim
    else:
      build c, memVal(dest.reg, off, e, min(e.align, dest.align)), k
      off += e.size
    skip k

proc build*(c: var Lower; dest: Val; n: Cursor) =
  ## Puts the value of `n` into memory that `n` does not read.
  let saved = c.next
  at c, n
  let x = unpar(n)
  if dest.ty.kind == TBad: unknownType c, "value of an unknown type", dest.ty
  elif isScalar(dest.ty): store c, dest, expr(c, x)
  elif x.exprKind == OconstrC: buildObject c, dest, x
  elif x.exprKind == AconstrC: buildArray c, dest, x
  elif x.exprKind == CallC: discard call(c, sub(x), dest, Anywhere)
  elif x.exprKind in {ConvC, CastC}: build c, dest, second(x)
  elif x.kind == StrLit and dest.ty.kind == TFlex:
    let s = strVal(x, c.m.prog.pool)
    let src = addrConst(c, stringAddress(c.m, s), plain(TPtr, 8))
    let a = addressReg(c, dest)
    emit c, OpCopy, a, src.reg, 0'i32, int64(s.len + 1)
  elif x.kind == StrLit and arrayLen(c.m.layout, dest.ty.cur) >= 0:     # an array of characters in a C file
    let s = strVal(x, c.m.prog.pool)
    let size = dest.ty.size
    let src = addrConst(c, stringAddress(c.m, s), plain(TPtr, 8))
    let a = addressReg(c, dest)
    if size > int64(s.len + 1): emit c, OpZero, a, 0'i32, 0'i32, size
    emit c, OpCopy, a, src.reg, 0'i32, min(size, int64(s.len + 1))
  else:
    let v = expr(c, x)
    if v.kind == VMem: copyAgg c, dest, v
    elif not isBad(v): unsupported c, "aggregate value"
  c.next = saved

proc constructed*(c: var Lower; n: Cursor): Val =
  result = tempFor(c, tyOf(c.m, sub(n)))
  if result.ty.kind != TAgg: result = unknownType(c, "constructor of an unknown type", result.ty)
  else: build c, result, n

proc cType(t: Ty): string =
  ## The C type for an operand of an emit, "" for one that C code cannot take.
  const Names = ["", "char", "short", "", "int", "", "", "", "long long"]
  let name = if t.size in [1'i64, 2'i64, 4'i64, 8'i64]: Names[int(t.size)] else: ""
  case t.kind
  of TInt: (if name.len > 0: "signed " & name else: "")
  of TUInt: (if name.len > 0: "unsigned " & name else: "")
  of TBool: (if t.size == 1'i64: "_Bool" else: "")
  of TFloat: (if t.size == 4'i64: "float" elif t.size == 8'i64: "double" else: "")
  of TPtr: "void *"
  else: ""

proc namesInC(c: var Lower): seq[string] =
  ## The variables of the proc as the compiler names them in its C code: `x.0` is `x_0` there.
  result = @[]
  for s in keys(uncheckedBorrow(c.locals)):
    var name = ""
    for ch in c.m.prog.pool.symString(s):
      if ch == '.': name.add '_'
      elif ch == '_': name.add "Q_"
      elif ch == 'Q': name.add "QQ"
      elif ch in {'a'..'z', 'A'..'Z', '0'..'9'}: name.add ch
      else:
        name = ""
        break
    if name.len > 0: result.add name

const EmitName = "an emit"

proc emittedCode(c: var Lower; n: Cursor): Val =
  ## C code between operands of Leng. It becomes a C function that gets the address of every operand, so the code reads
  ## and writes them where they are. `survey` has put the variables among them into memory, any other value gets a
  ## temporary.
  var params, body = ""
  var places: seq[Val] = @[]
  let pos = posOf(c.m.prog, n)
  var x = sub(n)
  while x.hasMore:
    if x.kind == StrLit:      # with its own position, for the reports
      var at = posOf(c.m.prog, x)
      if at.file.len == 0: at = pos
      body.add "\n# " & $max(at.line, 1'i32) & " \"" & at.file & "\"\n" & spaces(max(int(at.col), 0)) &
               strVal(x, c.m.prog.pool)
    else:
      let v = place(c, x)
      if isBad(v): return v
      let t = cType(v.ty)
      if t.len == 0 or v.kind notin {VImm, VReg, VMem}:
        return unsupported(c, "emit with an operand that is no number and no pointer")
      if places.len > 0: params.add ", "
      params.add t & " *lengi_e" & $places.len
      body.add "(*lengi_e" & $places.len & ")"
      places.add v
    skip x
  if places.len == 0: params = "void"
  var problem = ""
  let s = emitFunction(c.m.prog, params, body, namesInC(c), problem)
  if s == NoSymId: return unsupported(c, "emit with " & problem)
  let id = procId(c.m, s)
  c.m.procs[id].name = EmitName     # for the reports
  let base = reserve(c, places.len + 1)
  for i in 0 ..< places.len:
    var v = places[i]
    if v.kind != VMem:
      v = tempFor(c, v.ty)
      store c, v, places[i]
    discard addressReg(c, v, base + int32(i))
  at c, n
  let sig = c.m.procs[id].sig
  emitCall c, id, -1'i32, sig, base, -1'i32, places.len
  dropArguments c, base, -1'i32
  result = none(voidTy())

proc emitted*(c: var Lower; n: Cursor): Val {.discardable.} =
  ## C code in a proc, or a note of `ctoleng.nim`.
  let x = sub(n)
  let text = if x.hasMore and x.kind == StrLit: strVal(x, c.m.prog.pool) else: ""
  result = none(badTy())
  if text.startsWith(CProblem):
    result = unsupported(c, (if c.p.name == EmitName: "emit with C code that cannot be read: " else: "") &
                         text.substr(CProblem.len))
  elif text == CUnreachable:
    c.m.messages.add "the program gets to __builtin_unreachable()"
    emit c, OpNoReturn, 0'i32, 0'i32, 0'i32, int64(c.m.messages.len)
  else: result = emittedCode(c, n)

proc literal*(c: var Lower; n: Cursor; want: int32): Val =
  case n.kind
  of IntLit: result = immVal(intVal(n), tyOf(c.m, c.m.layout.base.intType))
  of UIntLit: result = immVal(cast[int64](uintVal(n)), tyOf(c.m, c.m.layout.base.uintType))
  of CharLit: result = immVal(int64(ord(charLit(n))), tyOf(c.m, c.m.layout.base.charType))
  of FloatLit: result = immVal(cast[int64](floatVal(n)), tyOf(c.m, c.m.layout.base.floatType))
  of StrLit:
    result = addrConst(c, stringAddress(c.m, strVal(n, c.m.prog.pool)), tyOf(c.m, c.m.layout.base.cstringType), want)
  of Symbol: result = load(c, symbol(c, n), want)
  else:
    if n.stmtKind == EmitS: result = emitted(c, n)
    elif n.kind == TagLit: result = unsupported(c, "expression " & tagName(c.m.prog.tags, resolvedTagId(n)))
    else: result = unsupported(c, "expression")

proc isPageMask(n: Cursor): bool =
  ## (bitnot T 4095)
  result = false
  if n.exprKind == BitnotC:
    var k = second(n)
    while k.exprKind in {SufC, ParC}: k = sub(k)
    result = k.kind == IntLit and intVal(k) == 4095'i64

proc pageOperand(c: Lower; n: Cursor): Cursor =
  ## What the cast `n` converts. If it computes the page of an address for a `ptr BaseChunk`, the address itself.
  result = second(n)
  let t = sub(n)
  if t.typeKind == LengType.PtrT and isChunk(c, sub(t)):
    var k = second(n)
    while k.exprKind in {CastC, ConvC, ParC}: k = if k.exprKind == ParC: sub(k) else: second(k)
    if k.exprKind == BitandC:
      let a = second(k)
      var b = a
      skip b
      if isPageMask(b): result = a

proc sizeResult(c: var Lower; x: int): Val = immVal(int64(x), tyOf(c.m, c.m.layout.base.uintType))

proc offsetOf(c: var Lower; n: Cursor): Val =
  let t = sub(n)
  let f = symId(second(n), c.m.prog.pool)
  var info = noField()
  if findField(c.m.layout, t, f, 0, info): result = sizeResult(c, info.offset)
  else: result = unsupported(c, "offsetof")

proc platformHolds*(n: Cursor): bool =
  platformTestHolds(n, Facts)

proc toObject(c: var Lower; v: Val; old: Ty; want: int32): Val =
  ## For `--array-bounds`: after a cast to a pointer.
  result = v
  if not c.m.mem.parts.on or v.kind != VReg or v.ty.kind != TPtr or cursorIsNil(v.ty.cur): return
  let e = elemTy(c, v.ty)
  if e.kind != TAgg: return
  if old.kind == TPtr and not cursorIsNil(old.cur):
    let before = resolve(c.m.layout, elemType(c.m.layout, old.cur))
    if not cursorIsNil(before) and before.toUniqueId == resolve(c.m.layout, e.cur).toUniqueId: return
  result = regVal(target(c, want), v.ty)
  emit c, OpObject, result.reg, v.reg, 0'i32, e.size

proc expr*(c: var Lower; n: Cursor; want = Anywhere): Val =
  ## The value of a scalar is in a register or a constant, that of an aggregate in memory.
  at c, n
  case n.exprKind
  of NoExpr: result = literal(c, n, want)
  of SufC: result = suffixed(c, n)
  of DerefC, AtC, PatC, DotC, BaseobjC, ErrvC, OvfC:
    let v = place(c, n)
    at c, n
    result = load(c, v, want)
  of ParC: result = expr(c, sub(n), want)
  of AddrC, HaddrC: result = addressOf(c, n, want)
  of NilC:
    let t = sub(n)
    result = immVal(0'i64, tyOf(c.m, (if t.hasMore: t else: c.m.layout.base.pointerType)))
    if result.ty.kind != TPtr: result.ty = tyOf(c.m, c.m.layout.base.pointerType)
  of InfC: result = immVal(0x7f800000'i64, plain(TFloat, 4))
  of NeginfC: result = immVal(0xff800000'i64, plain(TFloat, 4))
  of NanC: result = immVal(0x7fc00000'i64, plain(TFloat, 4))
  of FalseC: result = immVal(0'i64, boolTy(c))
  of TrueC: result = immVal(1'i64, boolTy(c))
  of DefinedC: result = immVal(int64(ord(platformHolds(n))), boolTy(c))
  of AndC, OrC: result = shortCircuit(c, n)
  of NotC:
    let v = convert(c, expr(c, sub(n)), boolTy(c))
    if isBad(v): return v
    let r = inReg(c, v)
    result = regVal(target(c, want), boolTy(c))
    emit c, OpNotBool, result.reg, r, 0'i32
  of NegC: result = unary(c, n, OpNeg, want)
  of BitnotC: result = unary(c, n, OpNot, want)
  of SizeofC, AlignofC:
    let t = typeInfo(c.m.layout, sub(n))
    if t.class == UnknownT: result = unknownType(c, "size of an unknown type", tyOf(c.m, sub(n)))
    else: result = sizeResult(c, (if n.exprKind == SizeofC: t.size else: t.align))
  of OffsetofC: result = offsetOf(c, n)
  of OconstrC, AconstrC: result = constructed(c, n)
  of AddC: result = arith(c, n, OpAdd, want)
  of SubC: result = arith(c, n, OpSub, want)
  of MulC: result = arith(c, n, OpMul, want)
  of DivC: result = arith(c, n, OpDivS, want)
  of ModC: result = arith(c, n, OpModS, want)
  of ShlC: result = arith(c, n, OpShl, want)
  of ShrC: result = arith(c, n, OpShrS, want)
  of BitandC: result = arith(c, n, OpAnd, want)
  of BitorC: result = arith(c, n, OpOr, want)
  of BitxorC: result = arith(c, n, OpXor, want)
  of EqC, NeqC, LeC, LtC: result = compare(c, n, want)
  of CastC, ConvC:
    let t = tyOf(c.m, sub(n))
    if t.kind == TBad: return unknownType(c, "conversion to an unknown type", t)
    let operand = pageOperand(c, n)
    if t.kind == TPtr: seekArray c, operand, true
    let x = unpar(operand)
    let v = if t.kind == TPtr and x.exprKind == AtC: load(c, index(c, x, BecomesPointer), want)
            else: expr(c, operand, want)
    at c, n
    c.arrayAlign = if v.kind == VMem and v.ty.kind == TAgg and t.kind == TPtr: v.align else: 0'i32
    result = toObject(c, convert(c, v, t, want), v.ty, want)
  of CallC: result = call(c, sub(n), none(voidTy()), want)
  of InstrC: result = intrinsic(c, n, want)

proc markRoot(c: var Lower; n: Cursor) =
  ## The variable that contains the place `n`.
  var x = n
  while true:
    if x.kind == Symbol:
      c.taken.incl symId(x, c.m.prog.pool)
      return
    case x.exprKind
    of DotC, AtC, ParC: x = sub(x)
    of BaseobjC:
      x = second(x)
      skip x
    else: return

proc partsIn(args: Cursor): int32 =
  ## Arguments that may need a copy, see `argument`.
  result = 0'i32
  var k = args
  while k.hasMore:
    if isPart(k): inc result
    skip k

proc survey*(c: var Lower; n: Cursor) =
  ## Finds variables with a taken address and counts what needs memory.
  if n.kind != TagLit: return
  if n.stmtKind == VarS:
    inc c.varCount
    if c.m.trackName.len > 0:
      var one = n
      let s = symId(takeVarDecl(one).name, c.m.prog.pool)
      if isTracked(c.m, symName(c.m.prog, s), n): c.taken.incl s
  case n.exprKind
  of OconstrC, AconstrC: inc c.tempCount
  of CallC: c.tempCount += 1'i32 + partsIn(second(n))
  of OvfC: c.usesOvf = true
  of AddrC, HaddrC: markRoot c, sub(n)
  of InstrC:
    if intrinsicOf(c, symId(sub(n), c.m.prog.pool)) in {ZeroMemOp, CopyMemOp, CmpMemOp}:
      var a = second(n)
      while a.hasMore:
        markRoot c, a
        skip a
  else:
    if n.stmtKind == OnerrS: c.tempCount += 1'i32 + partsIn(second(n))
    elif n.stmtKind == KeepovfS: c.usesOvf = true
    elif n.stmtKind == EmitS:     # C code gets the addresses of its operands, see `emittedCode`
      var a = sub(n)
      while a.hasMore:
        if a.kind != StrLit:
          markRoot c, a
          inc c.tempCount
        skip a
  var k = sub(n)
  while k.hasMore:
    survey c, k
    skip k

proc initializer(m: Machine; g: GlobalVar; name: string; value: Cursor; readOnly: bool) =
  ## `address` of the made proc is the constant to freeze after it ran.
  let p = newProc(SymId(0), "the initial value of " & name, value, Sig(params: @[], ret: voidTy(), varargs: false))
  if readOnly: p.address = g.address
  var c = newLower(m, p, value)
  survey c, value
  layoutFrame c, 0
  openBlock c
  let a = addrConst(c, g.address, g.ty)
  build c, memVal(a.reg, 0'i64, g.ty, g.ty.align), value
  emit c, OpStop, 0'i32, 0'i32, 0'i32
  finish c
  m.pending.add p
