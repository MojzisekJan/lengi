## Writes the Leng declarations for the types, variables and functions of a C file.
##
## In C an expression may do anything, in Leng only statements and calls do. So an expression is first made simple:
## what has an effect becomes statements in front of it, with variables for the values that are needed later. The
## operands are computed from left to right. C leaves the order open, and GCC may choose another one.

import std / [tables, strutils]
import "../compiler/src/lib" / nifcore
import "../compiler/src/models" / tags
import ctokens, cunit, cnodes, crecords, cparse, modules, arglists

type
  Out = object
    p: Program
    u: CUnit
    b: TokenBuf
    homes: seq[int32]         ## by block: where its variables are declared
    early: seq[bool]          ## by block: its variables are declared at its start
    firstAt, nextAt: seq[int32]     ## by block: the first with its home there, and the next with the same home, or -1
    firstCase, nextCase: seq[int32]    ## the same for the cases: by switch, and by case
    breaks, continues: seq[SymId]   ## the labels of the open loops and switches
    rest: SymId               ## the parameter with the variable arguments

proc newOut(p: Program; u: CUnit): Out =
  Out(p: p, u: u, b: createTokenBuf(256, p.pool, p.tags), homes: @[], early: @[], firstAt: @[], nextAt: @[],
      firstCase: @[], nextCase: @[], breaks: @[], continues: @[], rest: NoSymId)

proc open(o: var Out; tag: TagEnum; token = -1) =
  o.b.openTag cast[TagId](uint32(ord(tag)))
  if token >= 0:
    let t = o.u.w.tokens[token]
    while o.u.fileIds.len < o.u.w.files.len: o.u.fileIds.add NoFile
    if o.u.fileIds[int(t.file)] == NoFile:
      let name = o.u.w.files[int(t.file)]
      let whole = if name.startsWith("/") or o.u.root.len == 0: name else: o.u.root & "/" & name
      o.u.fileIds[int(t.file)] = o.p.pool.filenames.getOrIncl(whole)
    o.b.appendLineInfo o.u.fileIds[int(t.file)], t.line, t.col

proc close(o: var Out) = o.b.closeTag()
proc dot(o: var Out) = o.b.addDotToken()

proc finished(o: var Out): Cursor =
  ## Hands the buffer over to the program.
  var b = createTokenBuf(4, o.p.pool, o.p.tags)
  swap b, o.b
  result = addChunk(o.p, ensureMove(b))

proc addDecl(o: var Out; s: SymId; exported = "") =
  ## The finished buffer is a declaration of the module.
  let decl = o.finished
  setDecl o.p, s, decl
  if exported.len > 0: setExport o.p, exported, s

# Types

proc declareRecord(o: Out; t: TypeId)

proc writeType(o: var Out; typ: TypeId)

proc isEnv(u: CUnit; t: CType; i: int): bool =
  i < t.paramWords.len and t.paramWords[i] != 0'i32 and u.text(t.paramWords[i]) == EnvName

proc writeParams(o: var Out; typ: TypeId; names: seq[SymId]) =
  ## `names` are those of the definition, or none. Then only the environment of a closure in Nim 2 keeps its name.
  let t = addr o.u.types[int(typ)]      # `writeType` makes no types, so it stays there
  o.open ParamsTagId
  for i in 0 ..< t.params.len:
    o.open ParamTagId
    o.b.addSymDef(if i < names.len: names[i]
                   else: newSym(o.u, (if isEnv(o.u, t[], i): EnvName else: "p"), isLocal = true))
    o.dot
    o.writeType t.params[i]
    o.close
  if t.isVariadic or not t.hasPrototype:
    o.open ParamTagId
    o.b.addSymDef(if o.rest != NoSymId: o.rest else: newSym(o.u, "rest", isLocal = true))
    o.dot
    o.open VarargsTagId
    o.close
    o.close
  o.close
  if o.u.kindOf(t.elem) == VoidC: o.dot else: o.writeType t.elem

proc writeType(o: var Out; typ: TypeId) =
  let u = o.u
  let t = addr u.types[int(u.plain(typ))]      # as in `writeParams`. A copy would have all its fields
  case t.kind
  of VoidC:
    o.open VoidTagId
    o.close
  of BoolC:
    o.open BoolTagId
    o.close
  of IntC, FloatC:
    o.open(if t.kind == FloatC: FTagId elif t.signed: ITagId else: UTagId)
    o.b.addIntLit int64(t.size * 8)
    o.close
  of PointerC:
    if u.kindOf(t.elem) == FunctionC: o.writeType t.elem
    else:
      o.open PtrTagId
      var elem = t.elem
      while u.isVariableArray(elem): elem = u.elemOf(elem)
      if u.kindOf(elem) == RecordC and not u.isCompleteType(elem): o.writeType cunit.VoidT else: o.writeType elem
      o.close
  of FunctionC:
    o.open ProctypeTagId
    o.dot
    o.writeParams u.plain(typ), @[]
    o.dot
    o.close
  of ArrayC:
    o.open(if t.count >= 0: ArrayTagId else: FlexarrayTagId)
    o.writeType t.elem
    if t.count >= 0: o.b.addIntLit int64(t.count)
    o.close
  of RecordC, VectorC:
    declareRecord o, u.plain(typ)
    o.b.addSymUse t.sym
  of OddC:      # only the size counts
    o.open FTagId
    o.b.addIntLit 64'i64
    o.open ImportcTagId
    o.b.addStrLit "long double"
    o.close
    o.close

proc declareRecord(o: Out; t: TypeId) =
  let u = o.u
  if u.types[int(t)].isDeclared: return
  u.types[int(t)].isDeclared = true
  let rec = addr u.types[int(t)]
  var d = newOut(o.p, u)
  var placed = PlacedObject(size: rec.size, align: rec.align, fields: @[])
  d.open TypeTagId
  d.b.addSymDef rec.sym
  d.dot
  d.open(if rec.isUnion: UnionTagId else: ObjectTagId)
  if not rec.isUnion: d.dot
  for f in rec.fields:
    d.open FldTagId
    d.b.addSymDef f.sym
    d.dot
    d.writeType f.typ
    d.close
    placed.fields.add PlacedField(bit: f.bit, width: f.width)
  d.close
  d.close
  d.addDecl rec.sym
  setPlaced o.p, rec.sym, placed

# Expressions without effects

proc writeExpr(o: var Out; n: NodeId)
proc writeCond(o: var Out; n: NodeId)
proc declareName(o: Out; name: NameId)
proc writeInit(o: var Out; n: NodeId; typ: TypeId)

proc writeOdd(o: var Out; what: string; token: int) =
  o.open EmitTagId, token
  o.b.addStrLit CProblem & what
  o.close

proc writeNumber(o: var Out; v: int64; typ: TypeId) =
  let u = o.u
  case u.kindOf(typ)
  of BoolC:
    o.open(if v != 0'i64: TrueTagId else: FalseTagId)
    o.close
  of PointerC:
    if v == 0'i64:
      o.open NilTagId
      o.writeType typ
      o.close
    else:
      o.open CastTagId
      o.writeType typ
      o.writeNumber v, UlongT
      o.close
  else:
    let signed = u.isSigned(typ)
    o.open SufTagId
    if signed: o.b.addIntLit v else: o.b.addUIntLit cast[uint64](v)
    o.b.addStrLit (if signed: "i" else: "u") & $(u.sizeOf(typ) * 8)
    o.close

proc writeReal(o: var Out; v: float64; typ: TypeId) =
  let name = if o.u.sizeOf(typ) == 4: "f32" else: "f64"
  if v != v or v == Inf or v == -Inf:
    o.open CastTagId
    o.writeType typ
    o.open(if v != v: NanTagId elif v > 0.0: InfTagId else: NeginfTagId)
    o.close
    o.close
  else:
    o.open SufTagId
    o.b.addFloatLit v
    o.b.addStrLit name
    o.close

proc writeName(o: var Out; name: NameId) =
  if o.u.names[int(name)].isGlobal: declareName o, name
  o.b.addSymUse o.u.names[int(name)].sym

proc wideElement(u: CUnit; text: NodeId; i, size: int): int64 =
  ## Element `i` of a `WideTextN`, 0 behind its end.
  result = 0'i64
  let at = i * size
  let bytes = u.texts[int(u.nodes[int(text)].val)]
  if at + size <= bytes.len:
    for k in 0 ..< size: result = result or (int64(ord(bytes[at + k])) shl int64(8 * k))

proc wideText(o: Out; n: NodeId): NameId =
  ## A constant for a wide text that is no initial value.
  let u = o.u
  let x = u.nodes[int(n)]
  result = u.hiddenGlobal(u.arrayOf(u.qualified(u.elemOf(x.typ), {ConstQ}), u.countOf(x.typ)), int(x.token))
  u.names[int(result)].initial = n

proc writeTwo(o: var Out; tag: TagEnum; x: Node) =
  o.open tag, int(x.token)
  o.writeType x.typ
  o.writeExpr x.a
  o.writeExpr x.b
  o.close

proc operationTag(w: Word): TagEnum =
  case w
  of Plus: AddTagId
  of Minus: SubTagId
  of Star: MulTagId
  of Slash: DivTagId
  of Percent: ModTagId
  of ShlW: ShlTagId
  of ShrW: ShrTagId
  of Amp: BitandTagId
  of Pipe: BitorTagId
  of Caret: BitxorTagId
  of EqEq: EqTagId
  of NotEq: NeqTagId
  of Less, Greater: LtTagId
  else: LeTagId

proc isComparison(x: Node): bool = x.kind == BinaryN and Word(x.word) in Comparisons

proc writeCompare(o: var Out; x: Node) =
  o.open operationTag(Word(x.word)), int(x.token)
  if isSwapped(x.word):
    o.writeExpr x.b
    o.writeExpr x.a
  else:
    o.writeExpr x.a
    o.writeExpr x.b
  o.close

proc writeCond(o: var Out; n: NodeId) =
  ## As a `bool` of Leng.
  let u = o.u
  let x = u.nodes[int(n)]
  case x.kind
  of NumberN: o.writeNumber int64(ord(x.val != 0'i64)), cunit.BoolT
  of AndN, OrN:
    o.open (if x.kind == AndN: AndTagId else: OrTagId), int(x.token)
    o.writeCond x.a
    o.writeCond x.b
    o.close
  of NotN:
    o.open NotTagId, int(x.token)
    o.writeCond x.a
    o.close
  of CastN:
    if u.kindOf(x.typ) == IntC and u.kindOf(u.typeOf(x.a)) == BoolC: o.writeCond x.a
    elif u.kindOf(x.typ) == BoolC: o.writeCond x.a
    else:
      o.open NeqTagId, int(x.token)
      o.writeExpr n
      o.writeNumber 0'i64, x.typ
      o.close
  else:
    if isComparison(x): o.writeCompare x
    elif u.kindOf(x.typ) == BoolC: o.writeExpr n
    else:
      o.open NeqTagId, int(x.token)
      o.writeExpr n
      if u.kindOf(x.typ) == FloatC: o.writeReal 0.0, x.typ else: o.writeNumber 0'i64, x.typ
      o.close

proc writeArguments(o: var Out; first: NodeId) =
  var n = first
  while n != 0'i32:
    o.writeExpr n
    n = o.u.nodes[int(n)].next

const
  Atomics = ["AtomicLoad", "AtomicStore", "AtomicExchange", "AtomicFetchAdd", "AtomicFetchSub", "AtomicFetchAnd",
             "AtomicFetchOr", "AtomicFetchXor", "AtomicAddFetch", "AtomicSubFetch", "AtomicTestAndSet",
             "AtomicClear", "AtomicThreadFence"]     # in the order of the numbers in cnodes.nim

proc intrinsicSym(o: Out; name: string; x: Node): SymId =
  ## The declaration of an intrinsic for the types of these arguments.
  let u = o.u
  var key = name
  var types: seq[TypeId] = @[]
  var n = x.b
  while n != 0'i32:
    types.add u.plain(u.typeOf(n))
    key.add " " & $u.plain(u.typeOf(n))
    n = u.nodes[int(n)].next
  result = u.intrinsics.getOrDefault(key, NoSymId)
  if result != NoSymId: return
  result = newSym(u, name)
  u.intrinsics[key] = result
  var t = blankType(FunctionC, 1, 1)
  t.elem = x.typ
  t.params = types
  var d = newOut(o.p, u)
  d.open ProcTagId
  d.b.addSymDef result
  d.writeParams newType(u, t), @[]
  d.open PragmasTagId
  d.open IntrinsicTagId
  d.b.addStrLit name
  d.close
  d.close
  d.dot
  d.close
  d.addDecl result

proc writeIntrinsic(o: var Out; name: string; x: Node) =
  let s = intrinsicSym(o, name, x)
  o.open InstrTagId, int(x.token)
  o.b.addSymUse s
  o.writeArguments x.b
  o.close

proc writeAddress(o: var Out; x: Node) =
  let u = o.u
  let place = u.nodes[int(x.a)]
  if place.kind == NameN and u.names[int(place.val)].kind == FunctionName: o.writeName int32(place.val)
  elif place.kind in {TextN, WideTextN} or not u.isPlace(x.a):     # what is no place is an array in a value
    o.open CastTagId, int(x.token)
    o.writeType x.typ
    o.writeExpr x.a
    o.close
  else:
    if x.val != 0'i64: o.open ParTagId      # `argKind` in expressions.nim reads this
    o.open AddrTagId, int(x.token)
    o.writeExpr x.a
    o.close
    if x.val != 0'i64: o.close

proc isOpenEnded(u: CUnit; n: NodeId): bool =
  ## `n` is an array of at most one element at the end of a struct. Programs index it further, it stands for an array of
  ## unknown length.
  let x = u.nodes[int(n)]
  result = false
  if u.kindOf(x.typ) == ArrayC and u.countOf(x.typ) >= 0 and u.countOf(x.typ) <= 1 and x.kind == MemberN:
    let rec = u.typeOf(x.a)
    result = int(x.val) == u.fieldCount(rec) - 1

proc writePointer(o: var Out; n: NodeId) =
  ## A pointer from a call gets the type that it has in this file. In the file of the function the struct can be unknown.
  let x = o.u.nodes[int(n)]
  if x.kind == CallN:
    o.open CastTagId, int(x.token)
    o.writeType x.typ
    o.writeExpr n
    o.close
  else: o.writeExpr n

proc writeIndex(o: var Out; x: Node) =
  let isOpen = isOpenEnded(o.u, x.a)
  o.open (if isOpen: PatTagId else: AtTagId), int(x.token)
  if isOpen:
    o.open CastTagId
    o.writeType o.u.pointerTo(o.u.elemOf(o.u.typeOf(x.a)))
    o.writeExpr x.a
    o.close
  elif o.u.kindOf(o.u.typeOf(x.a)) == VectorC:
    let typ = o.u.typeOf(x.a)
    declareRecord o, o.u.plain(typ)
    o.open DotTagId, int(x.token)
    o.writeExpr x.a
    o.b.addSymUse o.u.fieldAt(typ, 0).sym
    o.b.addIntLit 0'i64
    o.close
  else: o.writeExpr x.a
  o.writeExpr x.b
  o.close

proc writeLoose(o: var Out; x: Node) =
  ## `*p` for a type with `aligned(1)` or `aligned(2)`. Leng has no such numbers, it is the member of a packed struct.
  let u = o.u
  let t = x.typ
  var rec = u.looseTypes.getOrDefault(t, cunit.NoType)
  if rec == cunit.NoType:
    var r = blankType(RecordC, 0, 1)
    r.isComplete = false
    r.sym = newSym(u, "unaligned")
    rec = newType(u, r)
    u.placeFields rec, @[RawField(word: 0'i32, typ: t, width: -1, align: u.alignOf(t), packed: true)], true, 0, 0
    u.looseTypes[t] = rec
  declareRecord o, rec
  o.open DotTagId, int(x.token)
  o.open DerefTagId, int(x.token)
  o.open CastTagId, int(x.token)
  o.writeType u.pointerTo(rec)
  o.writeExpr x.a
  o.close
  o.close
  o.b.addSymUse u.fieldAt(rec, 0).sym
  o.b.addIntLit 0'i64
  o.close

proc writeExpr(o: var Out; n: NodeId) =
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  case x.kind
  of NumberN: o.writeNumber x.val, x.typ
  of RealN: o.writeReal u.real(n), x.typ
  of TextN: o.b.addStrLit u.texts[int(x.val)]
  of WideTextN: o.writeName wideText(o, n)
  of NameN: o.writeName int32(x.val)
  of SizeN: o.b.addSymUse u.names[int(u.names[int(u.nodes[int(x.a)].val)].value)].sym
  of BinaryN:
    if isComparison(x):
      o.open CastTagId, token
      o.writeType x.typ
      o.writeCompare x
      o.close
    else: o.writeTwo operationTag(Word(x.word)), x
  of AndN, OrN, NotN:
    o.open CastTagId, token
    o.writeType x.typ
    o.writeCond n
    o.close
  of NegN, ComplementN:
    o.open (if x.kind == NegN: NegTagId else: BitnotTagId), token
    o.writeType x.typ
    o.writeExpr x.a
    o.close
  of CastN, DecayN:
    o.open CastTagId, token
    o.writeType x.typ
    o.writeExpr x.a
    o.close
  of AddressN: o.writeAddress x
  of DerefN:
    if u.isScalarType(x.typ) and u.alignOf(x.typ) < u.sizeOf(x.typ) or u.hasLowerAlign(x.typ): o.writeLoose x
    else:
      o.open DerefTagId, token
      o.writePointer x.a
      o.close
  of IndexN: o.writeIndex x
  of MemberN:
    let rec = u.typeOf(x.a)
    declareRecord o, u.plain(rec)
    o.open DotTagId, token
    o.writeExpr x.a
    o.b.addSymUse u.fieldAt(rec, int(x.val)).sym
    o.b.addIntLit 0'i64
    o.close
  of CallN:
    o.open CallTagId, token
    o.writeExpr x.a
    o.writeArguments x.b
    o.close
  of AtomicN: o.writeIntrinsic Atomics[int(x.val)], x
  of CompareSwapN: o.writeIntrinsic "AtomicCompareExchange", x
  of RecordN: o.writeInit n, x.typ
  of OddN: o.writeOdd u.texts[int(x.val)], token
  else: o.writeOdd "this expression", token

# Initial values

proc writeZero(o: var Out; typ: TypeId) =
  let u = o.u
  case u.kindOf(typ)
  of ArrayC, VectorC, RecordC:
    o.open(if u.kindOf(typ) == ArrayC: AconstrTagId else: OconstrTagId)
    o.writeType typ
    o.close
  of FloatC: o.writeReal 0.0, typ
  of OddC: o.writeOdd "a value of the type " & u.describe(typ), 0
  else: o.writeNumber 0'i64, typ

proc writeTextValue(o: var Out; n: NodeId; typ: TypeId) =
  ## A text as the value of an array.
  let u = o.u
  let x = u.nodes[int(n)]
  if x.kind == TextN: o.b.addStrLit u.texts[int(x.val)]
  else:
    let elem = u.elemOf(typ)
    o.open AconstrTagId, int(x.token)
    o.writeType typ
    for i in 0 ..< min(u.countOf(typ), u.countOf(x.typ)):
      o.writeNumber u.wrapped(wideElement(u, n, i, u.sizeOf(elem)), elem), elem
    o.close

proc numbersOf(u: CUnit; n: NodeId; typ: TypeId): string =
  ## The bytes of an array of integers, if it is a long list of constants with few gaps, else "".
  const Least = 32
  result = ""
  if u.nodeKind(n) != RecordN or u.kindOf(typ) != ArrayC or u.countOf(typ) < Least: return
  let elem = u.elemOf(typ)
  if u.kindOf(elem) != IntC: return
  var count = 0'i64
  var slot = u.nodes[int(n)].a
  while slot != 0'i32:
    let x = addr u.nodes[int(slot)]
    inc count
    if not u.isNumber(x.a) or x.val > 2'i64 * count + int64(Least): return
    slot = x.next
  if count < int64(Least): return
  let size = u.sizeOf(elem)
  slot = u.nodes[int(n)].a
  while slot != 0'i32:
    let x = addr u.nodes[int(slot)]
    let v = u.nodes[int(x.a)].val
    while result.len < int(x.val) * size: result.add '\0'
    for k in 0 ..< size: result.add char((v shr int64(8 * k)) and 0xff'i64)
    slot = x.next

proc writeValue(o: var Out; n: NodeId; typ: TypeId) =
  ## The value of a global variable, a field or an element. A text gives all bytes of an array in one step.
  let bytes = o.u.numbersOf(n, typ)
  if bytes.len > 0: o.b.addStrLit bytes
  else: o.writeInit n, typ

proc writeRecord(o: var Out; n: NodeId) =
  let u = o.u
  let typ = u.typeOf(n)
  let isRecord = u.kindOf(typ) == RecordC
  let isVector = u.kindOf(typ) == VectorC
  if isVector:
    o.open OconstrTagId, int(u.nodes[int(n)].token)
    o.writeType typ
    o.open KvTagId
    o.b.addSymUse u.fieldAt(typ, 0).sym
  o.open (if isRecord: OconstrTagId else: AconstrTagId), int(u.nodes[int(n)].token)
  o.writeType(if isVector: u.fieldAt(typ, 0).typ else: typ)
  var slot = u.nodes[int(n)].a
  var at = 0'i64
  while slot != 0'i32:
    let x = u.nodes[int(slot)]
    if isRecord:
      let f = u.fieldAt(typ, int(x.val))
      o.open KvTagId
      o.b.addSymUse f.sym
      o.writeValue x.a, f.typ
      o.close
    else:
      if at < x.val and u.countOf(typ) >= 0:
        # so many elements are zero, `buildArray` in expressions.nim reads this
        o.open KvTagId
        o.b.addIntLit x.val - at
        o.dot
        o.close
        at = x.val
      while at < x.val:
        o.writeZero u.elemOf(typ)
        inc at
      o.writeValue x.a, u.elemOf(typ)
      inc at
    slot = x.next
  o.close
  if isVector:
    o.close
    o.close

proc writeInit(o: var Out; n: NodeId; typ: TypeId) =
  let u = o.u
  if u.nodeKind(n) == RecordN: o.writeRecord n
  elif u.nodeKind(n) in {TextN, WideTextN} and u.kindOf(typ) == ArrayC: o.writeTextValue n, typ
  else: o.writeExpr n

# Declarations of a file

proc isConst(u: CUnit; typ: TypeId): bool =
  ## Not a variable that may change although the file says `const`.
  result = u.hasQualifier(typ, ConstQ) and not u.hasQualifier(typ, VolatileQ)
  if u.kindOf(typ) == ArrayC: result = result or u.isConst(u.elemOf(typ))

proc writeText(o: var Out; pragma: TagEnum; s: string) =
  o.open pragma
  o.b.addStrLit s
  o.close

proc isOpen(u: CUnit; x: CName): bool =
  ## Other files can use the name.
  x.isDefined and x.word != 0'i32 and (u.isShared or not (x.isStatic or x.isInline))

proc writeAlign(o: var Out; x: CName) =
  ## What the declaration or a typedef asks for, if the type does not have it.
  let u = o.u
  var t = x.typ
  while u.kindOf(t) == ArrayC: t = u.elemOf(t)
  let align = max(x.value, int64(u.alignOf(x.typ)))
  if align > int64(u.alignOf(u.plain(t))):
    o.open AlignTagId
    o.b.addIntLit align
    o.close

proc declareVariable(o: Out; name: NameId) =
  let u = o.u
  let x = u.names[int(name)]
  var d = newOut(o.p, u)
  let isImport = not x.isDefined
  let constant = isConst(u, x.typ) and not x.isThread and not isImport
  d.open (if x.isThread: TvarTagId elif constant: ConstTagId else: GvarTagId), int(x.token)
  d.b.addSymDef x.sym
  d.open PragmasTagId
  if isImport: d.writeText ImportcTagId, x.cname
  elif not x.isStatic: d.writeText ExportcTagId, x.cname
  d.writeAlign x
  d.close
  var typ = x.typ
  if u.kindOf(typ) == ArrayC and u.countOf(typ) < 0 and x.isDefined: typ = u.arrayOf(u.elemOf(typ), 1)
  d.writeType typ
  if x.initial == 0'i32 or isImport: d.dot
  elif u.nodes[int(x.initial)].emits: d.writeOdd "this initial value", int(x.token)
  else: d.writeValue x.initial, typ
  d.close
  d.addDecl x.sym, (if isImport or (x.isStatic and not u.isShared): "" else: x.cname)

proc writeHead(o: var Out; name: NameId; params: seq[SymId]) =
  ## `(proc` up to its pragmas.
  let x = o.u.names[int(name)]
  o.open ProcTagId, int(x.token)
  o.b.addSymDef x.sym
  o.writeParams o.u.plain(x.typ), params
  o.open PragmasTagId
  if not x.isDefined: o.writeText ImportcTagId, x.cname
  elif not x.isStatic: o.writeText ExportcTagId, x.cname
  o.close

proc declareFunction(o: Out; name: NameId) =
  let x = o.u.names[int(name)]
  var d = newOut(o.p, o.u)
  d.writeHead name, @[]
  d.dot
  d.close
  d.addDecl x.sym, (if isOpen(o.u, x): x.cname else: "")
  if x.isDefined: setCBody o.p, x.sym, o.u.number, name

proc declareName(o: Out; name: NameId) =
  if o.u.names[int(name)].isDeclared: return
  o.u.names[int(name)].isDeclared = true
  if o.u.names[int(name)].kind == FunctionName: declareFunction o, name
  else: declareVariable o, name

proc declareUnit*(p: Program; u: CUnit) =
  ## What other files can see and what runs around `main`. Everything else is declared when a function uses it.
  u.firstNode = u.nodes.len
  u.firstText = u.texts.len
  let o = newOut(p, u)
  for i in 0 ..< u.globals.len:
    let name = u.globals[i]
    let x = u.names[int(name)]
    if isOpen(u, x) or x.isDefined and x.first + x.last > 0'i32: declareName o, name

# Effects

proc simplify(o: var Out; n: NodeId): NodeId
proc exec(o: var Out; n: NodeId)
proc writeBlock(o: var Out; n: NodeId)

proc copyOf(u: CUnit; n: NodeId; a, b, c: NodeId): NodeId =
  ## The same operation with other operands.
  let x = u.nodes[int(n)]
  u.add(x.kind, x.typ, int(x.token), a, b, c, x.word, x.val)

proc hidden(u: CUnit; typ: TypeId; token: int): NodeId =
  let n = u.newLocal(0'i32, "value", u.plain(typ), token)
  u.names[int(n)].isKept = true
  result = u.nameNode(n, token)

proc declareLocal(o: var Out; name: NameId; value: NodeId) =
  let x = o.u.names[int(name)]
  o.open VarTagId, int(x.token)
  o.b.addSymDef x.sym
  if o.u.isVariableArray(x.typ): o.dot
  else:
    o.open PragmasTagId
    o.writeAlign x
    o.close
  o.writeType x.typ
  if value == 0'i32: o.dot else: o.writeInit value, x.typ
  o.close

proc isFixed(u: CUnit; n: NodeId): bool =
  ## No effect can change its value.
  let x = u.nodes[int(n)]
  case x.kind
  of NumberN, RealN, TextN, WideTextN, SizeN: true
  of NameN: u.names[int(x.val)].isKept
  of AddressN, DecayN: u.nodeKind(x.a) in {NameN, TextN, WideTextN}
  else: false

proc hold(o: var Out; n: NodeId): NodeId =
  ## A variable with the value of `n`, which has no effects.
  if isFixed(o.u, n) or o.u.kindOf(o.u.typeOf(n)) in {VoidC, FunctionC} or o.u.nodeKind(n) == OddN: return n
  result = hidden(o.u, o.u.typeOf(n), int(o.u.nodes[int(n)].token))
  o.declareLocal int32(o.u.nodes[int(result)].val), n

proc fixPlace(o: var Out; n: NodeId): NodeId =
  ## The same place, with addresses and indexes that do not change.
  let x = o.u.nodes[int(n)]
  case x.kind
  of MemberN: result = o.u.copyOf(n, o.fixPlace(x.a), 0'i32, 0'i32)
  of DerefN: result = o.u.copyOf(n, o.hold(x.a), 0'i32, 0'i32)
  of IndexN:
    let a = o.fixPlace(x.a)
    result = o.u.copyOf(n, a, o.hold(x.b), 0'i32)
  of CallN: result = o.hold(n)
  else: result = n

proc openAssign(o: var Out; place: NodeId; token: int) =
  o.open AsgnTagId, token
  o.writeExpr place

proc assign(o: var Out; place, value: NodeId; token: int) =
  o.openAssign place, token
  o.writeInit value, o.u.typeOf(place)
  o.close

proc isSimplePlace(u: CUnit; n: NodeId): bool =
  let x = u.nodes[int(n)]
  not x.emits and not x.calls

proc target(o: var Out; n: NodeId; needsFix: bool): NodeId =
  ## The place on the left side of an assignment.
  let simple = isSimplePlace(o.u, n)
  result = if o.u.nodes[int(n)].emits: o.simplify(n) else: n
  if needsFix or not simple: result = o.fixPlace(result)

proc isBitField(u: CUnit; n: NodeId): bool =
  let x = u.nodes[int(n)]
  x.kind == MemberN and u.fieldAt(u.typeOf(x.a), int(x.val)).width > 0

proc setPlace(o: var Out; place, value: NodeId; needsValue: bool; token: int): NodeId =
  ## Writes the value, the result is a node for what is there then.
  let u = o.u
  if not needsValue or isBitField(u, place) or not u.isScalarType(u.typeOf(place)):
    o.assign place, value, token
    result = place
  else:
    result = o.hold(value)
    o.assign place, result, token

proc assignment(o: var Out; n: NodeId; needsValue: bool): NodeId =
  let x = o.u.nodes[int(n)]
  let place = o.target(x.a, o.u.nodes[int(x.b)].emits or (needsValue and not isSimplePlace(o.u, x.a)))
  result = o.setPlace(place, o.simplify(x.b), needsValue, int(x.token))

proc update(o: var Out; n: NodeId; needsValue: bool): NodeId =
  ## `a += b` and `a++`.
  let u = o.u
  let x = u.nodes[int(n)]
  let place = o.target(x.a, u.nodes[int(x.b)].emits)
  if x.kind == StepN and needsValue:
    result = o.hold(place)
    u.nodes[int(x.c)] = u.nodes[int(result)]
    discard o.setPlace(place, o.simplify(x.b), false, int(x.token))
  else:
    u.nodes[int(x.c)] = u.nodes[int(place)]
    result = o.setPlace(place, o.simplify(x.b), needsValue, int(x.token))

proc openChoice(o: var Out; cond: NodeId; token: int) =
  ## `(ite cond`, two blocks have to follow.
  o.open IteTagId, token
  o.writeCond cond
  o.open StmtsTagId

proc otherwise(o: var Out) =
  o.close
  o.open StmtsTagId

proc closeChoice(o: var Out) =
  o.close
  o.close

proc branch(o: var Out; value, dest: NodeId; isVoid: bool) =
  if isVoid: o.exec value
  else:
    let v = o.simplify(value)
    o.assign dest, v, int(o.u.nodes[int(v)].token)

proc choice(o: var Out; n: NodeId): NodeId =
  let x = o.u.nodes[int(n)]
  let cond = o.simplify(x.a)
  let isVoid = o.u.kindOf(x.typ) == VoidC
  result = n
  if not isVoid:
    result = hidden(o.u, x.typ, int(x.token))
    o.declareLocal int32(o.u.nodes[int(result)].val), 0'i32
  o.openChoice cond, int(x.token)
  o.branch x.b, result, isVoid
  o.otherwise
  o.branch x.c, result, isVoid
  o.closeChoice
  if isVoid: result = o.u.numberNode(0'i64, IntT, int(x.token))

proc logic(o: var Out; n: NodeId; needsValue: bool): NodeId =
  ## `a && b` or `a || b`.
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  let a = o.simplify(x.a)
  if not u.nodes[int(x.b)].emits and needsValue: return u.copyOf(n, a, x.b, 0'i32)
  result = n
  if needsValue:
    result = hidden(u, IntT, token)
    o.declareLocal int32(u.nodes[int(result)].val), 0'i32
  o.openChoice a, token
  for isTrue in [true, false]:
    if not isTrue: o.otherwise
    if isTrue == (x.kind == AndN):
      if needsValue:
        let b = o.simplify(x.b)
        o.assign result, u.unary(Bang, u.unary(Bang, b, token), token), token
      else: o.exec x.b
    elif needsValue: o.assign result, u.numberNode(int64(ord(x.kind == OrN)), IntT, token), token
  o.closeChoice

proc simplifyList(o: var Out; first: NodeId): NodeId =
  ## Arguments. Those in front of one that needs statements are kept in variables.
  let u = o.u
  var all: seq[NodeId] = @[]
  var last = -1
  var n = first
  while n != 0'i32:
    if u.nodes[int(n)].emits: last = all.len
    all.add n
    n = u.nodes[int(n)].next
  if last < 0: return first
  for i in 0 ..< all.len:
    var v = o.simplify(all[i])
    if i < last: v = o.hold(v)
    all[i] = u.newNode(u.nodes[int(v)])
  result = u.list(all)

proc simplifyRecord(o: var Out; n: NodeId): NodeId =
  ## `{...}` whose values have effects.
  let u = o.u
  let x = u.nodes[int(n)]
  var slots: seq[NodeId] = @[]
  var slot = x.a
  while slot != 0'i32:
    let y = u.nodes[int(slot)]
    var v = o.simplify(y.a)
    if u.nodeKind(v) notin {RecordN, TextN, WideTextN}: v = o.hold(v)
    slots.add u.add(SlotN, cunit.NoType, int(y.token), v, val = y.val)
    slot = y.next
  result = u.add(RecordN, x.typ, int(x.token), u.list(slots))

proc blockValue(o: var Out; n: NodeId): NodeId =
  ## `({ ... })`
  let u = o.u
  let x = u.nodes[int(n)]
  result = u.numberNode(0'i64, IntT, int(x.token))
  if x.b != 0'i32:
    result = hidden(u, x.typ, int(x.token))
    o.declareLocal int32(u.nodes[int(result)].val), 0'i32
    # the last statement sets the variable
    let last = u.nodes[int(x.b)]
    if u.kindOf(x.typ) != VoidC:
      let assignment = u.add(AssignN, x.typ, int(last.token), result, last.a)    # moves `u.nodes`
      u.nodes[int(x.b)].a = assignment
  o.writeBlock x.a

proc argKind(u: CUnit; typ: TypeId): ArgKind =
  ## What `va_arg` with this type reads.
  case u.kindOf(typ)
  of RecordC: StructArg
  of PointerC: PointerArg
  of FloatC: (if u.sizeOf(typ) == 8: FloatArg else: Float32Arg)
  of IntC, BoolC: (if u.sizeOf(typ) == 8: LongArg elif u.sizeOf(typ) == 4: IntArg else: SmallArg)
  else: AnyArg

proc nextArgument(o: var Out; n: NodeId): NodeId =
  ## `va_arg`: the first field of the list is the address of the next argument, each has 8 bytes.
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  let list = o.hold(o.simplify(x.a))
  let place = u.deref(u.convert(list, u.pointerTo(CharPtrT), token), token)
  let at = o.hold(place)
  o.assign place, u.binary(Plus, at, u.numberNode(8'i64, IntT, token), token), token
  o.exec u.helperCall("lengi_va_arg", cunit.VoidT, [at, u.numberNode(int64(ord(u.argKind(x.typ))), IntT, token)], token)
  let isRecord = u.kindOf(x.typ) == RecordC      # the argument is the address of a copy
  let held = if isRecord: u.pointerTo(x.typ) else: x.typ
  result = u.deref(u.convert(at, u.pointerTo(held), token), token)
  if isRecord: result = u.deref(result, token)
  result = o.hold(result)

proc startArguments(o: var Out; n: NodeId): NodeId =
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  let list = o.simplify(x.a)
  result = u.numberNode(0'i64, IntT, token)
  if o.rest == NoSymId:
    o.writeOdd "va_start in a function without variable arguments", token
    return
  o.openAssign u.deref(u.convert(list, u.pointerTo(VoidPtrT), token), token), token
  o.b.addSymUse o.rest
  o.close

proc overflow(o: var Out; n: NodeId): NodeId =
  ## The flag of Leng is only set, never cleared.
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  let first = o.simplify(x.a)
  let a = if u.nodes[int(x.b)].emits or u.nodes[int(x.c)].emits: o.hold(first) else: first
  let second = o.simplify(x.b)
  let b = if u.nodes[int(x.c)].emits: o.hold(second) else: second
  let place = o.simplify(x.c)
  let typ = u.plain(u.typeOf(a))
  let value = hidden(u, typ, token)
  o.declareLocal int32(u.nodes[int(value)].val), 0'i32
  o.open KeepovfTagId, token
  o.writeTwo operationTag(Word(x.word)), u.nodes[int(u.add(BinaryN, typ, token, a, b))]
  o.writeExpr value
  o.close
  result = hidden(u, cunit.BoolT, token)
  o.open VarTagId, token
  o.b.addSymDef u.names[int(u.nodes[int(result)].val)].sym
  o.dot
  o.writeType cunit.BoolT
  o.open OvfTagId
  o.close
  o.close
  o.assign u.deref(place, token), value, token
  result = u.convert(result, IntT, token)

proc atomicValue(o: var Out; n: NodeId; needsValue: bool): NodeId =
  ## An atomic operation whose result is the new value. Leng gives the old one, and nothing for a store.
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  var args: seq[NodeId] = @[]
  var arg = o.simplifyList(x.b)
  while arg != 0'i32:
    args.add o.hold(arg)
    arg = u.nodes[int(arg)].next
  let value = args[1]
  for i in 0 ..< args.len: args[i] = u.newNode(u.nodes[int(args[i])])
  if Word(x.word) == Assign:
    o.writeExpr u.atomicNode(int(x.val), cunit.VoidT, args, token)
    return value
  let old = o.hold(u.atomicNode(int(x.val), x.typ, args, token))
  if not needsValue: result = value
  else: result = o.hold(u.convert(u.binary(Word(x.word), old, value, token), x.typ, token))

proc writeUnreachable(o: var Out; token: int) =
  o.open EmitTagId, token
  o.b.addStrLit CUnreachable
  o.close

proc vectorValue(o: var Out; n: NodeId): NodeId =
  let x = o.u.nodes[int(n)]
  result = o.u.oddNode("vector operations", x.typ, int(x.token))

proc simplify(o: var Out; n: NodeId): NodeId =
  ## Writes statements for the effects of `n`. The result is an expression without them, it has to be used before
  ## anything else is written.
  let u = o.u
  let x = u.nodes[int(n)]
  if not x.emits: return n
  let token = int(x.token)
  case x.kind
  of AssignN: result = o.assignment(n, true)
  of UpdateN, StepN: result = o.update(n, true)
  of CondN: result = o.choice(n)
  of AndN, OrN: result = o.logic(n, true)
  of CommaN:
    o.exec x.a
    result = o.simplify(x.b)
  of BinaryN, IndexN:
    var a = o.simplify(x.a)
    if u.nodes[int(x.b)].emits or isSwapped(x.word): a = if x.kind == IndexN: o.fixPlace(a) else: o.hold(a)
    result = u.copyOf(n, a, o.simplify(x.b), 0'i32)
  of CallN:
    var f = o.simplify(x.a)
    let args = o.simplifyList(x.b)
    if args != x.b and not isFixed(u, f): f = x.a
    result = u.copyOf(n, f, args, 0'i32)
  of BlockN: result = o.blockValue(n)
  of CompoundN:
    result = u.nameNode(int32(x.val), token)
    o.assign result, o.simplify(x.a), token
  of VaArgN: result = o.nextArgument(n)
  of VaStartN: result = o.startArguments(n)
  of OverflowN: result = o.overflow(n)
  of AtomicN:
    if x.word != 0'i32: result = o.atomicValue(n, true)
    else: result = u.copyOf(n, 0'i32, o.simplifyList(x.b), 0'i32)
  of CompareSwapN: result = u.copyOf(n, 0'i32, o.simplifyList(x.b), 0'i32)
  of RecordN: result = o.simplifyRecord(n)
  of VectorN: result = o.vectorValue(n)
  of UnreachableN:
    o.writeUnreachable token
    result = u.numberNode(0'i64, IntT, token)
  else: result = u.copyOf(n, o.simplify(x.a), 0'i32, 0'i32)

proc readsVolatile(u: CUnit; n: NodeId; isRead = true): bool =
  ## An expression without effects reads something that is `volatile`. `isRead` is false for a place of which only the
  ## address is needed.
  let x = u.nodes[int(n)]
  case x.kind
  of NameN, DerefN, IndexN, MemberN:
    if isRead and u.hasQualifier(x.typ, VolatileQ) and u.kindOf(x.typ) notin {VoidC, ArrayC, FunctionC}: return true
    case x.kind
    of DerefN: result = u.readsVolatile(x.a)
    of IndexN: result = u.readsVolatile(x.a, false) or u.readsVolatile(x.b)
    of MemberN: result = u.readsVolatile(x.a, false)
    else: result = false
  of AddressN, DecayN: result = u.readsVolatile(x.a, false)
  of NotN, NegN, ComplementN, CastN: result = u.readsVolatile(x.a)
  of BinaryN, AndN, OrN: result = u.readsVolatile(x.a) or u.readsVolatile(x.b)
  else: result = false

proc readVolatile(o: var Out; n: NodeId) =
  ## `*p;` with a pointer to something `volatile` is a read, every other expression without effects is left out.
  if not o.u.readsVolatile(n): return
  var value = n
  while o.u.nodeKind(value) == CastN and o.u.kindOf(o.u.typeOf(value)) == VoidC: value = o.u.nodes[int(value)].a
  discard o.hold(value)

proc exec(o: var Out; n: NodeId) =
  ## The effects of an expression whose value nobody uses.
  let u = o.u
  let x = u.nodes[int(n)]
  if not x.emits and not x.calls:
    o.readVolatile n
    return
  case x.kind
  of AssignN: discard o.assignment(n, false)
  of UpdateN, StepN: discard o.update(n, false)
  of CondN:
    let cond = o.simplify(x.a)
    o.openChoice cond, int(x.token)
    o.exec x.b
    o.otherwise
    o.exec x.c
    o.closeChoice
  of AndN, OrN: discard o.logic(n, false)
  of CommaN:
    o.exec x.a
    o.exec x.b
  of BlockN: o.writeBlock x.a
  of CallN: o.writeExpr o.simplify(n)
  of AtomicN:
    if x.word != 0'i32: discard o.atomicValue(n, false)
    else: o.writeExpr o.simplify(n)
  of CompareSwapN: o.writeExpr o.simplify(n)
  of OddN: o.writeExpr n
  of VaArgN, VaStartN, OverflowN, CompoundN, VectorN, UnreachableN, RecordN: discard o.simplify(n)
  else:
    o.exec x.a
    if x.kind in {BinaryN, IndexN}: o.exec x.b

# Statements

proc writeLabel(o: var Out; s: SymId; token: int) =
  o.open LabTagId, token
  o.b.addSymDef s
  o.close

proc jump(o: var Out; s: SymId; token: int) =
  o.open JmpTagId, token
  o.b.addSymUse s
  o.close

proc homeOf(o: Out; scope: int32): int32 =
  result = scope
  while o.homes[int(result)] != result: result = o.homes[int(result)]

proc isInside(u: CUnit; inner, outer: int32): bool =
  var s = inner
  while s >= 0'i32:
    if s == outer: return true
    s = u.blocks[int(s)].parent
  result = false

proc findHomes(o: var Out) =
  ## A jump may go into a block or past a declaration. The variables that it could miss are declared at the start of a
  ## block which has both ends of the jump in it.
  let u = o.u
  for i in 0 ..< u.blocks.len:
    o.homes.add int32(i)
    o.early.add false
  for i in 0 ..< u.labels.len:
    let l = u.labels[i]
    o.early[int(l.scope)] = true
    for source in l.jumps:
      var common = l.scope
      while common >= 0'i32 and not isInside(u, source, common): common = u.blocks[int(common)].parent
      if common < 0'i32 or common == l.scope: continue
      o.early[int(common)] = true
      var s = l.scope
      while s != common:
        # the outermost home counts
        if isInside(u, o.homes[int(s)], common) : o.homes[int(s)] = common
        s = u.blocks[int(s)].parent
  for i in 0 ..< u.blocks.len:
    o.firstAt.add(-1'i32)
    o.nextAt.add(-1'i32)
  for i in countdown(u.blocks.len - 1, 0):       # from the end, so that each list is in the order of the file
    let home = int(o.homeOf(int32(i)))
    o.nextAt[i] = o.firstAt[home]
    o.firstAt[home] = int32(i)

proc linkCases(o: var Out) =
  let u = o.u
  for i in 0 ..< int(u.switchCount): o.firstCase.add(-1'i32)
  for i in 0 ..< u.cases.len: o.nextCase.add(-1'i32)
  for i in countdown(u.cases.len - 1, 0):
    let owner = int(u.cases[i].owner)
    o.nextCase[i] = o.firstCase[owner]
    o.firstCase[owner] = int32(i)

proc openScope(o: var Out; scope: int32; token: int) =
  let u = o.u
  o.open ScopeTagId, token
  var i = int(o.firstAt[int(scope)])
  while i >= 0:
    for k in 0 ..< u.blocks[i].hoisted.len: o.declareLocal u.blocks[i].hoisted[k], 0'i32
    if o.early[i] or i != int(scope):
      for k in 0 ..< u.blocks[i].vars.len:
        let name = u.blocks[i].vars[k]
        if not u.isVariableArray(u.names[int(name)].typ): o.declareLocal name, 0'i32
    i = int(o.nextAt[i])

proc variableArray(o: var Out; n: NodeId) =
  ## Its size in bytes is the value of the declaration.
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  let name = int32(x.val)
  let size = int32(u.names[int(name)].value)
  o.declareLocal size, o.simplify(u.sizeNode(x.typ, token))
  var elem = u.elemOf(x.typ)
  while u.isVariableArray(elem): elem = u.elemOf(elem)
  o.open VarTagId, token
  o.b.addSymDef u.names[int(name)].sym
  o.dot
  o.open FlexarrayTagId
  o.writeType elem
  o.close
  o.b.addSymUse u.names[int(size)].sym
  o.close

proc variable(o: var Out; n: NodeId; scope: int32) =
  let u = o.u
  let x = u.nodes[int(n)]
  let name = int32(x.val)
  if u.isVariableArray(x.typ): o.variableArray n
  elif x.word != 0'i32:       # the value uses the variable itself
    if not o.early[int(scope)] and o.homeOf(scope) == scope: o.declareLocal name, 0'i32
    o.assign u.nameNode(name, int(x.token)), o.simplify(x.a), int(x.token)
  else:
    let value = if x.a == 0'i32: 0'i32 else: o.simplify(x.a)
    if not o.early[int(scope)] and o.homeOf(scope) == scope: o.declareLocal name, value
    elif value != 0'i32: o.assign u.nameNode(name, int(x.token)), value, int(x.token)

proc pointerJump(o: var Out; n: NodeId) =
  ## `goto *p`. A label is a number here, the choice is a `case`.
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  let value = u.convert(o.simplify(x.a), UlongT, token)
  o.open CaseTagId, token
  o.writeExpr value
  for i in 0 ..< u.pointed.len:
    let label = u.pointed[i]
    o.open OfTagId
    o.open RangesTagId
    o.writeNumber int64(label) + 1'i64, UlongT
    o.close
    o.open StmtsTagId
    o.jump u.labels[int(label)].sym, token
    o.close
    o.close
  o.open ElseTagId
  o.open StmtsTagId
  o.writeOdd "a goto to an address that is no label of the function", token
  o.close
  o.close
  o.close

proc freeBlocks(o: var Out; token: int) =
  ## The end of the memory from `alloca`.
  let u = o.u
  if u.allocas == 0'i32: return
  var f = blankType(FunctionC, 1, 1)
  f.elem = cunit.VoidT
  f.params = @[VoidPtrT]
  f.paramWords = @[0'i32]
  let release = u.functionNamed(wordId(u.w, "lengi_release"), newType(u, f), token)
  o.writeExpr u.call(u.nameNode(release, token), @[u.nameNode(u.allocas, token)], token)

proc statement(o: var Out; n: NodeId; scope: int32)

proc statements(o: var Out; first: NodeId; scope: int32) =
  var n = first
  while n != 0'i32:
    o.statement n, scope
    n = o.u.nodes[int(n)].next

proc writeBlock(o: var Out; n: NodeId) =
  let x = o.u.nodes[int(n)]
  o.openScope int32(x.val), int(x.token)
  o.statements x.a, int32(x.val)
  o.close

proc leaveUnless(o: var Out; cond: NodeId; token: int) =
  ## The test of a loop.
  let c = o.simplify(cond)
  o.open IteTagId, token
  o.writeCond c
  o.dot
  o.jump o.breaks[o.breaks.len - 1], token
  o.close

proc loop(o: var Out; body, cond, step: NodeId; testsFirst: bool; token: int) =
  ## `cond` and `step` may be 0.
  let u = o.u
  let past = newSym(u, "past", true)
  let next = newSym(u, "next", true)
  o.breaks.add past
  o.continues.add next
  let isWhile = testsFirst and cond != 0'i32 and not u.nodes[int(cond)].emits
  o.open (if isWhile: WhileTagId else: LoopTagId), token
  if isWhile: o.writeCond cond
  o.open StmtsTagId
  if testsFirst and not isWhile and cond != 0'i32: o.leaveUnless cond, token
  o.writeBlock body
  o.writeLabel next, token
  if step != 0'i32: o.exec step
  if not testsFirst: o.leaveUnless cond, int(u.nodes[int(cond)].token)
  o.close
  o.close
  o.writeLabel past, token
  discard o.breaks.pop()
  discard o.continues.pop()

proc switch(o: var Out; n: NodeId) =
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  let past = newSym(u, "past", true)
  let typ = u.typeOf(x.a)
  let value = o.simplify(x.a)
  o.breaks.add past
  o.open CaseTagId, token
  o.writeExpr value
  var other = past
  var i = int(o.firstCase[int(x.val)])
  while i >= 0:
    let c = u.cases[i]
    let target = u.labels[int(c.label)].sym
    if c.isDefault: other = target
    else:
      o.open OfTagId
      o.open RangesTagId
      if c.lo != c.hi: o.open RangeTagId
      o.writeNumber c.lo, typ
      if c.lo != c.hi:
        o.writeNumber c.hi, typ
        o.close
      o.close
      o.open StmtsTagId
      o.jump target, token
      o.close
      o.close
    i = int(o.nextCase[i])
  o.open ElseTagId
  o.open StmtsTagId
  o.jump other, token
  o.close
  o.close
  o.close
  o.writeBlock x.b
  o.writeLabel past, token
  discard o.breaks.pop()

proc statement(o: var Out; n: NodeId; scope: int32) =
  let u = o.u
  let x = u.nodes[int(n)]
  let token = int(x.token)
  case x.kind
  of BlockS: o.writeBlock n
  of ExprS: o.exec x.a
  of VarS: o.variable n, scope
  of IfS:
    let cond = o.simplify(x.a)
    o.open IteTagId, token
    o.writeCond cond
    o.writeBlock x.b
    if x.c != 0'i32: o.writeBlock x.c else: o.dot
    o.close
  of WhileS: o.loop x.b, x.a, 0'i32, true, token
  of DoS: o.loop x.b, x.a, 0'i32, false, token
  of ForS:
    o.openScope int32(x.val), token
    o.statements x.a, int32(x.val)
    o.loop x.d, x.b, x.c, true, token
    o.close
  of SwitchS: o.switch n
  of LabelS: o.writeLabel u.labels[int(x.val)].sym, token
  of GotoS: o.jump u.labels[int(x.val)].sym, token
  of PointerGotoS: o.pointerJump n
  of BreakS: o.jump o.breaks[o.breaks.len - 1], token
  of ContinueS: o.jump o.continues[o.continues.len - 1], token
  of ReturnS:
    if x.a == 0'i32 or u.kindOf(u.typeOf(x.a)) == VoidC:
      if x.a != 0'i32: o.exec x.a
      o.freeBlocks token
      o.open RetTagId, token
      o.dot
    else:
      var v = o.simplify(x.a)
      if u.allocas != 0'i32: v = o.hold(v)
      o.freeBlocks token
      o.open RetTagId, token
      o.writeExpr v
    o.close
  else: o.writeOdd "this statement", token

proc endOfFunction(o: var Out; name: NameId) =
  ## A function may end without a value as long as the caller does not use it.
  let u = o.u
  let typ = u.elemOf(u.names[int(name)].typ)
  let token = int(u.names[int(name)].token)
  o.freeBlocks token
  if u.kindOf(typ) == VoidC: return
  if u.names[int(name)].cname == "main":
    o.open RetTagId, token
    o.writeNumber 0'i64, typ
  else:
    let v = hidden(u, typ, token)
    o.declareLocal int32(u.nodes[int(v)].val), 0'i32
    o.open RetTagId, token
    o.writeExpr v
  o.close

proc problemBody(o: var Out) =
  let u = o.u
  o.open StmtsTagId, u.problemToken
  o.writeOdd u.problem, u.problemToken
  o.close
  u.problem = ""

proc translate*(p: Program; u: CUnit; name: NameId): Cursor =
  ## The whole proc for a function with a body.
  var params: seq[NameId] = @[]
  let body = functionBody(u, name, params)
  var o = newOut(p, u)
  if u.types[int(u.plain(u.names[int(name)].typ))].isVariadic: o.rest = newSym(u, "rest", true)
  var syms: seq[SymId] = @[]
  for n in params: syms.add u.names[int(n)].sym
  o.writeHead name, syms
  if u.failed: o.problemBody
  else:
    o.findHomes
    o.linkCases
    o.open StmtsTagId, int(u.names[int(name)].token)
    if u.allocas != 0'i32: o.declareLocal u.allocas, u.numberNode(0'i64, VoidPtrT, u.problemToken)
    o.writeBlock body
    o.endOfFunction name
    if u.failed: o.writeOdd u.problem, u.problemToken
    o.close
    u.problem = ""
  o.close
  result = o.finished
  u.nodes.shrink u.firstNode
  u.texts.shrink u.firstText
