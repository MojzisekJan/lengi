## Writes the instructions of one proc: registers, labels, blocks with their variables, conversions, loads and stores.
## `expressions.nim` and `lower.nim` decide what to write.
##
## The types of intermediate results are those of the C code lengc generates: literals are `long long`, operands go
## through the usual arithmetic conversions of C and the result is cast to the type the node names.

import std / [tables, sets]
import platform, values, memory, modules, layout, code, symbols

type
  ValKind* = enum
    VNone,  ## no value: void, or something unsupported
    VImm,   ## the constant `imm`
    VReg,   ## in register `reg`
    VMem,   ## in memory at register `reg` plus `imm`
    VBits   ## a bit field there, `width` bits from `pos`

  Val* = object
    kind*: ValKind
    reg*: int32
    align*: int32
    imm*: int64
    ty*: Ty
    pos, width: int32
    skew: int32    ## how far a bit field is behind a multiple of `align`

  LengthKind* = enum
    NoLength, SeqLength, StringLength   ## see `lengthStored` in lower.nim

  Label = object
    pc, blk: int32

  Blk = object
    ## What is a pair of braces in the C code.
    parent: int32
    slots: int32  ## the first slot of its variables
    next*: int32  ## the first register of its variables
    hidden: int32 ## the first entry of `hides` that is its own

  Hidden = object
    ## What a name meant before a declaration of the open blocks.
    sym: SymId
    wasLocal: bool      ## else it was a name of the program, or none
    val: Val
    typ: Cursor

  Lower* = object
    m*: Machine
    p*: Proc
    node*, user*: Cursor          ## the last nodes with a position, see `Position`
    nodeIdx*: int32               ## index in `p.positions`, -1 when it is not there yet
    next*: int32                  ## the next free register
    slot*, temp: int32            ## the register of the next variable and temporary in memory
    ovfReg*, retReg*: int32
    arrayNode*: int               ## the field that `seekArray` has found, or 0
    arrayLevels*: int             ## how many times it has to be an array
    arrayAlign*: int32            ## of the array that the last cast made a pointer, or 0. In a packed struct it is low.
    isEnd*: bool                  ## nothing of a larger object follows the last `place`, for `--array-bounds`
    locals*: Table[SymId, Val]
    types*: LocalTypes            ## of `locals`, only with `FusesProducts`
    taken*: HashSet[SymId]        ## variables with a taken address
    vflags*: HashSet[SymId]       ## flags that only exist as a jump target
    labels: seq[Label]            ## a jump has the number of its label until `resolveJumps`
    named*: Table[SymId, int32]   ## the labels that the program names
    blocks: seq[Blk]
    hides: seq[Hidden]
    blk: int32                    ## the open block
    breaks*: seq[int32]           ## the label behind each open loop and case, the innermost last
    varCount*, tempCount*: int32  ## what needs memory at most, see `survey`
    triesLock*: bool         ## the proc is `tryAcquireSys`
    start*: NifLineInfo      ## for `--coverage`, see `startOfBody`
    isC*: bool               ## the proc is a function of a C file
    usesOvf*: bool
    inlined*: int32               ## see `Position`
    isFirst*: bool                ## the statement is the first one of its block
    length*: LengthKind           ## of the field that `field` saw last, with the type of its object in `lengthOf`
    lengthOf*: Cursor
    lengths*: Table[SymId, (LengthKind, Cursor)]   ## pointers to such a field: `inc s.len` goes through one

const
  Anywhere* = -1'i32

proc boolTy*(c: Lower): Ty = tyOf(c.m, c.m.layout.base.boolType)

proc isLibFile*(m: Machine; f: FileId): bool =
  let i = int(f)
  while m.fromLib.len <= i: m.fromLib.add 0'i8
  if m.fromLib[i] == 0'i8:
    m.fromLib[i] = if libraryPart(m.prog.pool.filenames[f]) >= 0: 1'i8 else: 2'i8
  result = m.fromLib[i] == 1'i8

proc isOwn(m: Machine; n: Cursor): bool =
  let info = rawLineInfo(n)
  result = info.isValid and not isLibFile(m, info.file)

proc firstOwn(m: Machine; n: Cursor; dest: var Cursor): bool =
  if isOwn(m, n):
    dest = n
    return true
  result = false
  if n.kind == TagLit:
    var k = sub(n)
    while k.hasMore:
      if firstOwn(m, k, dest): return true
      skip k

proc startOfBody*(m: Machine; body: Cursor): NifLineInfo =
  ## The first place of a proc in a file of the program, not valid for a proc of the library.
  var place = body
  result = if not cursorIsNil(body) and firstOwn(m, body, place): rawLineInfo(place) else: default(NifLineInfo)

proc placeOfStatement*(m: Machine; n: Cursor; start: NifLineInfo; place: var Cursor): bool =
  ## For `--coverage`: the node with the place of a statement in a file of the program. A template of the library such
  ## as `echo` may leave only the arguments with a place there, or the list around its statements. A hook that was
  ## inlined has the places of the fields of its type, which are not behind `start`.
  if n.kind != TagLit or n.stmtKind in {NoStmt, LabS, MflagS, VflagS}: false
  elif isOwn(m, n):
    place = n
    true
  elif n.stmtKind in {StmtsS, ScopeS, AlwaysS}: false
  elif firstOwn(m, n, place):
    let info = rawLineInfo(place)
    info.file == start.file and info.line >= start.line
  else: false

proc at*(c: var Lower; n: Cursor) =
  ## The next instructions belong to this node, if it has a position.
  if n.kind == DotToken or cursorIsNil(n): return
  let info = rawLineInfo(n)
  if info.isValid:
    c.node = n
    c.nodeIdx = -1'i32
    if not isLibFile(c.m, info.file): c.user = n

proc emit*(c: var Lower; i: Instr) =
  if c.nodeIdx < 0'i32:
    c.nodeIdx = int32(c.p.positions.len)
    c.p.positions.add Position(node: c.node, user: c.user, pos: noPos(), userPos: noPos())
    c.p.spots.add Spot(site: NoSite, inlined: c.inlined, line: 0'i32, known: false, userInLib: false)
  c.p.code.add i
  c.p.lines.add c.nodeIdx

proc emit*(c: var Lower; op: Op; a, b, d: int32; imm = 0'i64) = emit(c, instr(op, a, b, d, imm))

proc reserve*(c: var Lower; n: int): int32 =
  ## The first of `n` registers in a row.
  result = c.next
  c.next += int32(n)
  if c.next > c.p.nregs: c.p.nregs = c.next

proc tmp*(c: var Lower): int32 = reserve(c, 1)

proc target*(c: var Lower; want: int32): int32 =
  ## The register that the caller wants, or a new one for `Anywhere`.
  if want >= 0'i32: want else: tmp(c)

proc none*(ty: Ty): Val = Val(kind: VNone, reg: 0'i32, align: 1'i32, imm: 0'i64, ty: ty)
proc immVal*(x: int64; ty: Ty): Val = Val(kind: VImm, reg: 0'i32, align: 1'i32, imm: x, ty: ty)
proc regVal*(r: int32; ty: Ty): Val = Val(kind: VReg, reg: r, align: 1'i32, imm: 0'i64, ty: ty)
proc memVal*(r: int32; off: int64; ty: Ty; align: int32): Val =
  Val(kind: VMem, reg: r, align: align, imm: off, ty: ty)

proc bitsVal*(obj: Val; ty: Ty; info: FieldInfo): Val =
  let align = min(min(ty.align, obj.align), 8'i32)
  Val(kind: VBits, reg: obj.reg, align: align, imm: obj.imm + int64(info.offset), ty: ty, pos: int32(info.bitPos),
      width: int32(info.bitWidth), skew: int32(info.offset mod int(align)))

proc unsupported*(c: var Lower; what: string): Val {.discardable.} =
  ## Reported when the program gets there, a program may contain what it never runs.
  c.m.messages.add what
  emit c, OpUnsupported, 0'i32, 0'i32, 0'i32, int64(c.m.messages.len - 1)
  result = none(badTy())

proc unknownType*(c: var Lower; what: string; t: Ty): Val {.discardable.} =
  let why = if cursorIsNil(t.cur): "" else: whyUnknown(c.m.layout, t.cur)
  result = unsupported(c, if why.len > 0: what & ": " & why else: what)

proc isBad*(v: Val): bool {.inline.} = v.kind == VNone

proc newLabel*(c: var Lower): int32 =
  result = int32(c.labels.len)
  c.labels.add Label(pc: -1'i32, blk: -1'i32)

proc here*(c: var Lower; l: int32) =
  ## The label is at the next instruction.
  c.labels[l] = Label(pc: int32(c.p.code.len), blk: c.blk)

proc goto*(c: var Lower; l: int32) =
  ## A jump out of blocks also ends the variables in them, see `resolveJumps`.
  if c.slot > c.p.slotLo: emit c, OpJmpOut, l, c.blk, c.slot
  else: emit c, OpJmp, l, 0'i32, 0'i32

proc openBlock*(c: var Lower) =
  c.blocks.add Blk(parent: c.blk, slots: c.slot, next: c.next, hidden: int32(c.hides.len))
  c.blk = int32(c.blocks.len - 1)

proc hide(c: var Lower; s: SymId) =
  ## Only a name that meant something else before is noted. A C file can use a variable of one branch of a `switch`
  ## in another one, so the other names stay known behind their block.
  let old = c.locals.getOrDefault(s, none(voidTy()))
  if old.kind == VNone and not hasDecl(c.m.prog, s): return
  var h = Hidden(sym: s, wasLocal: old.kind != VNone, val: old, typ: default(Cursor))
  when FusesProducts: h.typ = c.types.getOrDefault(s, default(Cursor))
  c.hides.add h
  if c.lengths.len > 0 and c.lengths.hasKey(s): c.lengths.del s

proc setLocal*(c: var Lower; s: SymId; v: Val) =
  ## Declares a variable of the open block. As in C it hides one of the same name in a block around it.
  hide c, s
  c.locals[s] = v

proc setNoLocal*(c: var Lower; s: SymId) =
  ## The name is one of a variable of the program until the block ends.
  hide c, s
  if c.locals.hasKey(s): c.locals.del s
  when FusesProducts:
    if c.types.hasKey(s): c.types.del s

proc endNames(c: var Lower; first: int) =
  while c.hides.len > first:
    let h = c.hides.pop()
    if h.wasLocal: c.locals[h.sym] = h.val
    elif c.locals.hasKey(h.sym): c.locals.del h.sym
    when FusesProducts:
      if not cursorIsNil(h.typ): c.types[h.sym] = h.typ
      elif c.types.hasKey(h.sym): c.types.del h.sym
    if c.lengths.len > 0 and c.lengths.hasKey(h.sym): c.lengths.del h.sym

proc closeBlock*(c: var Lower) =
  ## The variables of the block do not exist after it.
  let b = c.blocks[c.blk]
  if c.slot > b.slots: emit c, OpRelease, 0'i32, b.slots, c.slot
  endNames c, int(b.hidden)
  c.blk = b.parent
  c.next = b.next

proc isInside(c: Lower; inner, outer: int32): bool =
  var b = inner
  while b >= 0'i32:
    if b == outer: return true
    b = c.blocks[b].parent
  result = false

proc position(c: var Lower; label: int32): int32 =
  ## A label that is nowhere can only be in a damaged file. The jump then leads to a message.
  result = c.labels[label].pc
  if result < 0'i32:
    result = int32(c.p.code.len)
    unsupported c, "jump to a label that is not in the proc"
    c.labels[label].pc = result

proc resolveJumps(c: var Lower) =
  ## Label numbers become positions, and a jump releases the variables of the blocks it leaves.
  for i in 0 ..< c.p.code.len:
    let op = c.p.code[i].op
    if op == OpJmpOut:
      let l = c.labels[c.p.code[i].a]
      var b = c.p.code[i].b
      var left = -1'i32
      while b >= 0'i32 and not isInside(c, l.blk, b):
        left = b
        b = c.blocks[b].parent
      let to = position(c, c.p.code[i].a)     # the code may move
      c.p.code[i].a = to
      if left < 0'i32 or c.blocks[left].slots >= c.p.code[i].c: c.p.code[i].op = OpJmp
      else: c.p.code[i].b = c.blocks[left].slots
    elif isJump(op):
      let to = position(c, c.p.code[i].a)
      c.p.code[i].a = to
    elif op == OpSwitch:
      let t = int(c.p.code[i].c)
      for k in 0 ..< c.m.tables[t].len:
        let to = position(c, c.m.tables[t][k])
        c.m.tables[t][k] = to

proc moveTo*(c: var Lower; v: Val; r: int32) =
  ## Of a scalar.
  case v.kind
  of VImm: emit c, OpConst, r, 0'i32, 0'i32, v.imm
  of VReg:
    if v.reg != r: emit c, OpMov, r, v.reg, 0'i32
  of VMem, VBits, VNone: discard

proc inReg*(c: var Lower; v: Val): int32 =
  if v.kind == VReg: result = v.reg
  else:
    result = tmp(c)
    moveTo c, v, result

proc addressReg*(c: var Lower; v: Val; want = Anywhere): int32 =
  ## The address of something in memory.
  if v.imm == 0'i64 and want < 0'i32: result = v.reg
  else:
    result = target(c, want)
    emit c, OpLea, result, v.reg, 0'i32, v.imm

proc extOp(t: Ty): Op =
  if t.kind == TInt:
    case t.size
    of 1'i64: result = OpSext8
    of 2'i64: result = OpSext16
    of 4'i64: result = OpSext32
    else: result = OpNop
  else:
    case t.size
    of 1'i64: result = OpZext8
    of 2'i64: result = OpZext16
    of 4'i64: result = OpZext32
    else: result = OpNop

proc extend(x: int64; t: Ty): int64 =
  case extOp(t)
  of OpSext8: result = int64(cast[int8](x))
  of OpSext16: result = int64(cast[int16](x))
  of OpSext32: result = int64(cast[int32](x))
  of OpZext8: result = x and 0xff'i64
  of OpZext16: result = x and 0xffff'i64
  of OpZext32: result = x and 0xffffffff'i64
  else: result = x

proc fitsIn(a, b: Ty): bool =
  ## Every value of the integer type `a` has the same canonical form in `b`.
  if b.size == 8'i64 or a.kind == TBool: return true
  if a.kind == TInt: return b.kind == TInt and a.size <= b.size
  result = a.size < b.size or (a.size == b.size and b.kind != TInt)

proc wrap*(c: var Lower; r: int32; ty: Ty) =
  let op = extOp(ty)
  if op != OpNop: emit c, op, r, r, 0'i32

proc bitsOf32(x: float32): int64 = int64(cast[uint32](x))

proc floatBits(x: float64; size: int64): int64 =
  if size == 4'i64: bitsOf32(float32(x))
  else: cast[int64](x)

proc floatConv(c: var Lower; k: FloatConv; v: Val; ty: Ty; want: int32; imm = 0'i64): Val =
  let s = inReg(c, v)
  result = regVal(target(c, want), ty)
  emit c, instr(OpFloatConv, result.reg, s, 0'i32, imm, uint8(ord(k)), int16(v.ty.size))

proc toFloat(c: var Lower; v: Val; ty: Ty; want: int32): Val =
  let small = ty.size == 4'i64
  if v.ty.kind == TFloat:
    if v.ty.size == ty.size:
      result = v
      result.ty = ty
    elif v.kind == VImm and small: result = immVal(floatBits(cast[float64](v.imm), 4'i64), ty)
    else: result = floatConv(c, (if small: F64ToF32 else: F32ToF64), v, ty, want)
  elif v.ty.kind == TInt:
    result = floatConv(c, (if small: IntToF32 else: IntToF64), v, ty, want)
  else:
    result = floatConv(c, (if small: UIntToF32 else: UIntToF64), v, ty, want)

proc emitFloat*(c: var Lower; f: FloatOp; dest, a, b: int32; size: int64) =
  emit c, instr(OpFloat, dest, a, b, 0'i64, uint8(ord(f)), int16(size))

proc convert*(c: var Lower; v: Val; ty: Ty; want = Anywhere): Val =
  ## A C cast between scalars.
  if v.kind == VNone or ty.kind == TBad: return v
  if ty.kind == TVoid: return none(ty)
  if v.kind == VMem and ty.kind == TPtr:   # an array becomes a pointer to its first element
    result = regVal(addressReg(c, v, want), ty)
  elif isScalar(v.ty) != isScalar(ty): result = unsupported(c, "conversion between a scalar and an aggregate")
  elif not isScalar(ty):
    result = v
    result.ty = ty
  elif ty.kind == TFloat: result = toFloat(c, v, ty, want)
  elif v.ty.kind == TFloat:
    if ty.kind == TBool:
      let s = inReg(c, v)
      let zero = tmp(c)
      emit c, OpConst, zero, 0'i32, 0'i32
      result = regVal(target(c, want), ty)
      emitFloat c, FNe, result.reg, s, zero, v.ty.size
    else:
      result = floatConv(c, FloatToInt, v, ty, want, (if ty.kind == TInt: ty.size else: -ty.size))
  elif ty.kind == TBool:
    if v.kind == VImm: result = immVal(int64(ord(v.imm != 0'i64)), ty)
    elif v.ty.kind == TBool: result = v
    else:
      result = regVal(target(c, want), ty)
      emit c, OpToBool, result.reg, v.reg, 0'i32
  elif v.kind == VImm: result = immVal(extend(v.imm, ty), ty)
  elif fitsIn(v.ty, ty):
    result = v
    result.ty = ty
  else:
    result = regVal(target(c, want), ty)
    emit c, extOp(ty), result.reg, v.reg, 0'i32

proc promote*(t: Ty): Ty =
  if t.kind == TFloat or t.size >= 4'i64: t else: plain(TInt, 4)

proc usual*(a, b: Ty): Ty =
  ## The usual arithmetic conversions.
  if a.kind == TFloat or b.kind == TFloat:
    let wide = (a.kind == TFloat and a.size == 8'i64) or (b.kind == TFloat and b.size == 8'i64)
    return plain(TFloat, if wide: 8 else: 4)
  let x = promote(a)
  let y = promote(b)
  if x.kind == TPtr or y.kind == TPtr: return plain(TUInt, 8)
  if x.size == y.size: result = if x.kind == TUInt: x else: y
  elif x.size > y.size: result = x
  else: result = y

proc load*(c: var Lower; v: Val; want = Anywhere): Val =
  ## A scalar in memory becomes one in a register.
  if v.kind notin {VMem, VBits} or not isScalar(v.ty): return v
  result = regVal(target(c, want), v.ty)
  if v.kind == VBits:
    let place = bitOperand(v.ty.kind == TInt, v.align, v.skew)
    emit c, instr(OpLoadBits, result.reg, v.reg, place, v.imm, uint8(v.pos), int16(v.width))
    return
  let valid = validIndex(c.m, v.ty)
  if v.ty.size == 8'i64 and v.align == 8'i32 and valid < 0'i32:
    emit c, OpLoad8, result.reg, v.reg, 0'i32, v.imm
  else:
    let op = if valid >= 0'i32: OpLoadValid
             elif v.ty.kind == TInt and v.ty.size < 8'i64: OpLoadS
             else: OpLoadU
    let values = if valid >= 0'i32: validOperand(c.m[], int(valid)) else: 0'i32
    emit c, instr(op, result.reg, v.reg, values, v.imm, uint8(v.ty.size), int16(v.align))

proc store*(c: var Lower; dest, v: Val) =
  ## Of a scalar, with the conversion to the type of `dest`.
  if dest.kind == VNone or v.kind == VNone: return
  if dest.kind == VReg:
    moveTo c, convert(c, v, dest.ty, dest.reg), dest.reg
  else:
    let x = convert(c, v, dest.ty)
    if dest.kind == VBits:
      let place = bitOperand(false, dest.align, dest.skew)
      emit c, instr(OpStoreBits, dest.reg, inReg(c, x), place, dest.imm, uint8(dest.pos), int16(dest.width))
    elif x.kind == VImm and x.imm == int64(cast[int32](x.imm)):
      emit c, instr(OpStoreI, dest.reg, int32(x.imm), 0'i32, dest.imm, uint8(dest.ty.size), int16(dest.align))
    else:
      emit c, instr(OpStore, dest.reg, inReg(c, x), 0'i32, dest.imm, uint8(dest.ty.size), int16(dest.align))

proc smallAlign*(v: Val): uint8 =
  ## What the C compiler may expect of the address, as it fits into an instruction.
  uint8(min(v.align, 128'i32))

proc copyAgg*(c: var Lower; dest, v: Val) =
  if dest.kind != VMem or v.kind != VMem: return
  if dest.ty.size > 0'i64:
    let a = addressReg(c, dest)
    let b = addressReg(c, v)
    emit c, instr(OpCopy, a, b, 0'i32, dest.ty.size, smallAlign(v), int16(smallAlign(dest)))

proc addrConst*(c: var Lower; p: Pointer; ty: Ty; want = Anywhere): Val =
  c.m.consts.add p
  result = regVal(target(c, want), ty)
  emit c, OpAddrConst, result.reg, 0'i32, 0'i32, int64(c.m.consts.len - 1)

proc newVar*(c: var Lower; name: string; ty: Ty; align: int32; node: Cursor): int64 =
  result = int64(c.m.vars.len)
  c.m.vars.add VarInfo(site: newSite(c.m.mem, name, posOf(c.m.prog, node)), size: ty.size, align: align)

proc tempFor*(c: var Lower; ty: Ty): Val =
  ## Memory for an aggregate without a name.
  let r = c.temp
  inc c.temp
  let node = c.node
  emit c, OpTemp, r, 0'i32, 0'i32, newVar(c, "temporary", ty, ty.align, node)
  result = memVal(r, 0'i64, ty, ty.align)

proc newLower*(m: Machine; p: Proc; node: Cursor): Lower =
  Lower(m: m, p: p, node: node, user: node, nodeIdx: -1'i32, locals: initTable[SymId, Val](),
        types: initTable[SymId, Cursor](), taken: initHashSet[SymId](), vflags: initHashSet[SymId](),
        named: initTable[SymId, int32](), blk: -1'i32, inlined: -1'i32, length: NoLength,
        lengths: initTable[SymId, (LengthKind, Cursor)]())

proc layoutFrame*(c: var Lower; params: int) =
  ## parameters, address of the result, overflow flag, variables in memory, temporaries, other registers
  c.retReg = int32(params)
  c.ovfReg = c.retReg + 1'i32
  c.p.slotLo = c.ovfReg + 1'i32
  c.slot = c.p.slotLo
  c.p.tempLo = c.p.slotLo + c.varCount
  c.temp = c.p.tempLo
  c.next = c.temp + c.tempCount
  c.p.nregs = c.next

proc finish*(c: var Lower) =
  resolveJumps c
  c.p.slotHi = c.slot
  c.p.tempHi = c.temp
  c.p.clearLo = c.p.slotLo
  c.p.clearHi = c.p.tempHi
  if c.m.clearsAll:
    c.p.clearLo = if c.p.sig.ret.kind == TAgg: c.retReg + 1'i32 else: c.retReg
    c.p.clearHi = c.p.nregs
  c.p.ready = true
