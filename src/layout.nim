## Types: sizes and offsets as the C compiler lays them out, and the static type of expressions. The rules are the same
## on x86-64 Linux and ARM64 macOS, the sizes that differ are in `platform.nim`.
##
## `typeOf` gives the C type where Leng says something else, `sizeof` is a `(u 64)`. C also converts arguments and
## results between integer types without a `conv` in the Leng file. `convert` in `emitter.nim` does
## that, called by `expressions.nim` and `lower.nim`.

import std / [tables, strutils]
import platform, modules, cheaders, textcheck

type
  TypeClass* = enum
    UnknownT    ## not a type, or a type whose layout only a C header knows
    IntT, UIntT, FloatT, BoolT, CharT, PtrT, ProcT, VoidT, AggT, ArrayT, FlexT

  TypeInfo* = object
    class*: TypeClass
    size*, align*: int
    typ*: Cursor        ## the resolved type, names followed to their declaration

  FieldInfo* = object
    sym*: SymId
    typ*: Cursor        ## as written in the declaration
    offset*: int        ## in bytes; of a bit field: of the unit it is in
    bitPos*, bitWidth*: int  ## `bitWidth` is 0 when it is not a bit field

  LocalTypes* = Table[SymId, Cursor]
    ## The types of the parameters and variables of the running proc.

  ObjLayout = object
    size, align: int
    known: bool
    problem: string     ## why it is not known, or ""
    base: Cursor        ## the type of the parent object, or a nil cursor
    fields: seq[FieldInfo]  ## own fields, those of anonymous objects and unions included

  BaseTypes* = object
    ## Types of nodes that do not name theirs.
    intType*, uintType*, floatType*, charType*, boolType*, cstringType*, pointerType*: Cursor
    bySuffix: Table[string, Cursor]

  Layout* = object
    prog*: Program
    base*: BaseTypes
    named: Table[SymId, TypeInfo]
    inPlace: Table[int, TypeInfo]    ## by `toUniqueId` of the type node
    objects: Table[int, ObjLayout]   ## by `toUniqueId` of the body
    pointers: Table[int, Cursor]     ## `(ptr T)` by `toUniqueId` of T
    keepAlive: seq[Cursor]           ## a key must not be freed, its address would be used again
    typeDepth: int                   ## of the open calls of `typeOf`

proc parseType(p: Program; s: string): Cursor =
  var b = parseFromBuffer(s, "lengi", 8, p.pool, p.tags)
  result = beginRead(b)

proc baseTypes(p: Program): BaseTypes =
  result = BaseTypes(intType: parseType(p, "(i 64)"), uintType: parseType(p, "(u 64)"),
                     floatType: parseType(p, "(f 64)"), charType: parseType(p, "(c 8)"),
                     boolType: parseType(p, "(bool)"), cstringType: parseType(p, "(aptr (c 8))"),
                     pointerType: parseType(p, "(ptr (void))"), bySuffix: initTable[string, Cursor]())
  for s in ["i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64"]:
    result.bySuffix[s] = parseType(p, "(" & substr(s, 0, 0) & " " & substr(s, 1) & ")")

proc suffixType*(l: Layout; suffix: string): Cursor =
  ## Of a literal like `5'i32`, a nil cursor for an unknown suffix.
  l.base.bySuffix.getOrDefault(suffix, default(Cursor))

proc initLayout*(p: Program): Layout =
  Layout(prog: p, base: baseTypes(p), named: initTable[SymId, TypeInfo](), inPlace: initTable[int, TypeInfo](),
         objects: initTable[int, ObjLayout](), pointers: initTable[int, Cursor](), keepAlive: @[])

proc emptyLayout(): ObjLayout =
  ObjLayout(size: 0, align: 1, known: false, problem: "", base: default(Cursor), fields: @[])

proc typeInfo*(l: var Layout; typ: Cursor): TypeInfo
proc whyUnknown*(l: var Layout; typ: Cursor): string
proc varType*(l: var Layout; decl: Cursor; env: LocalTypes): Cursor

proc resolve*(l: Layout; typ: Cursor): Cursor =
  ## Follows names to the body of their declaration. A nil cursor for an unknown name.
  result = typ
  var steps = 0
  while result.kind == Symbol or result.kind == SymbolDef:
    let d = findDecl(l.prog, symId(result, l.prog.pool))
    inc steps
    if cursorIsNil(d) or d.stmtKind != TypeS or steps > 100: return default(Cursor)
    result = asTypeDecl(d).body

proc lengthOf(e: Cursor): int =
  ## Of an array, -1 when it is no literal. lengc accepts nothing else.
  case e.kind
  of IntLit: int(intVal(e))
  of UIntLit: int(uintVal(e))
  else: -1

proc enumValue*(efld: Cursor): int64 =
  ## lengc accepts only a literal as the value.
  var v = sub(efld)
  skip v
  case v.kind
  of IntLit: intVal(v)
  of UIntLit: int64(uintVal(v))
  else: 0'i64

type
  Placer* = object
    ## GCC's record layout. `bits` is the next free bit, in a union the size so far.
    bits*, align*: int
    isUnion*: bool

proc roundUp*(x, unit: int): int {.inline.} = (x + unit - 1) div unit * unit

proc place*(p: var Placer; size, align: int): int =
  ## The byte offset of a member that is not a bit field.
  p.align = max(p.align, align)
  if p.isUnion:
    result = 0
    p.bits = max(p.bits, size * 8)
  else:
    result = roundUp(p.bits, align * 8) div 8
    p.bits = (result + size) * 8

proc placeBits(p: var Placer; f: var FieldInfo; unit: TypeInfo; align: int; packed: bool) =
  ## A bit field continues after the previous one, unless it would then cross a border of its type.
  p.align = max(p.align, align)
  let unitBits = unit.size * 8
  var at = if p.isUnion: 0 else: p.bits
  if align > (if packed: 1 else: unit.align): at = roundUp(at, align * 8)
  if not packed and at mod unitBits + f.bitWidth > unitBits: at = roundUp(at, unitBits)
  if packed:
    f.offset = at div 8
  else:
    f.offset = at div unitBits * unit.size
  f.bitPos = at - f.offset * 8
  if p.isUnion: p.bits = max(p.bits, f.bitWidth)
  else: p.bits = at + f.bitWidth

proc finish*(p: Placer): int = roundUp(p.bits, p.align * 8) div 8

proc pragmaNumber(pragmas: Cursor; kind: LengPragma): int =
  let p = findPragma(pragmas, kind)
  if cursorIsNil(p): return 0
  let n = sub(p)
  result = if not n.hasMore: 0 elif n.kind == IntLit: int(intVal(n)) elif n.kind == UIntLit: int(uintVal(n)) else: 0

proc declAlign*(l: var Layout; pragmas, typ: Cursor): int =
  ## The alignment of a variable or constant with these pragmas.
  max(typeInfo(l, typ).align, pragmaNumber(pragmas, AlignP))

proc placeField(l: var Layout; o: var ObjLayout; p: var Placer; n: Cursor; packed: bool) =
  var c = n
  let d = takeFieldDecl(c)
  if hasPragma(d.pragmas, NodeclP) or hasPragma(d.pragmas, HeaderP): return # not in the C struct
  let t = typeInfo(l, d.typ)
  if t.class == UnknownT:
    o.known = false
    if o.problem.len == 0: o.problem = whyUnknown(l, d.typ)
    return
  let align = max(if packed: 1 else: t.align, pragmaNumber(d.pragmas, AlignP))
  var f = FieldInfo(sym: symId(d.name, l.prog.pool), typ: d.typ, offset: 0, bitPos: 0,
                    bitWidth: pragmaNumber(d.pragmas, BitsP))
  if f.bitWidth > 0: placeBits(p, f, t, align, packed)
  else: f.offset = place(p, t.size, align)
  o.fields.add f

proc placeBody(l: var Layout; o: var ObjLayout; body: Cursor; packed: bool): Placer

proc placeAnonymous(l: var Layout; o: var ObjLayout; p: var Placer; body: Cursor; packed: bool) =
  ## An object or union without a name. `packed` of the outer object is not inherited in C, only the
  ## member as a whole is no longer aligned.
  let first = o.fields.len
  let inner = placeBody(l, o, body, false)
  let offset = place(p, finish(inner), if packed: 1 else: inner.align)
  for i in first ..< o.fields.len: o.fields[i].offset += offset

proc placeBody(l: var Layout; o: var ObjLayout; body: Cursor; packed: bool): Placer =
  result = Placer(bits: 0, align: 1, isUnion: body.typeKind == UnionT)
  var n = sub(body)
  if not result.isUnion:
    if n.kind == Symbol:
      o.base = n
      let b = typeInfo(l, n)
      if b.class == UnknownT: o.known = false
      else: discard place(result, b.size, if packed: 1 else: b.align)
    skip n
  while n.hasMore:
    if n.substructureKind == FldU:
      placeField l, o, result, n, packed
    elif n.typeKind == ObjectT or n.typeKind == UnionT:
      placeAnonymous l, o, result, n, packed
    elif isUnionBranch(n):
      let b = asUnionBranch(n).body
      if b.typeKind == ObjectT: placeAnonymous l, o, result, b, packed
    else:
      o.known = false
    skip n

type
  CField = object
    name: string
    offset: int
  CStruct = object
    name: string
    size, align: int
    fields: seq[CField]

proc cStruct(name: string; dest: var CStruct): bool =
  ## The structs of C headers that std declares without all of their fields.
  result = true
  case name
  of "struct tm":
    dest = CStruct(name: name, size: 56, align: 8, fields: @[])
    for i, f in ["tm_sec", "tm_min", "tm_hour", "tm_mday", "tm_mon", "tm_year", "tm_wday", "tm_yday", "tm_isdst"]:
      dest.fields.add CField(name: f, offset: i * 4)
    dest.fields.add CField(name: "tm_gmtoff", offset: 40)
    dest.fields.add CField(name: "tm_zone", offset: 48)
  of "struct sigaction":
    dest = CStruct(name: name, size: ActionSize, align: 8, fields: @[
      CField(name: "sa_handler", offset: 0), CField(name: "sa_sigaction", offset: 0),
      CField(name: "sa_mask", offset: 8), CField(name: "sa_flags", offset: FlagsAt)])
  of "struct timeval":
    dest = CStruct(name: name, size: 16, align: 8, fields: @[
      CField(name: "tv_sec", offset: 0), CField(name: "tv_usec", offset: 8)])
  of "struct itimerval":
    dest = CStruct(name: name, size: 32, align: 8, fields: @[
      CField(name: "it_interval", offset: 0), CField(name: "it_value", offset: 16)])
  else: result = false

proc pragmaText(p: Program; pragmas: Cursor; kind: LengPragma): string =
  let a = findPragma(pragmas, kind)
  if cursorIsNil(a) or not sub(a).hasMore: "" else: strVal(sub(a), p.pool)

proc fieldNames(p: Program; body: Cursor; names: var seq[string]): bool =
  ## The C names of the fields of an imported object. False if it has something else than fields.
  var n = sub(body)
  if body.typeKind == ObjectT:
    if n.kind == Symbol: return false
    skip n
  while n.hasMore:
    if n.substructureKind != FldU: return false
    let d = takeFieldDecl(n)
    let name = pragmaText(p, d.pragmas, ImportcP)
    names.add if name.len > 0: name else: p.pool.symBasename(symId(d.name, p.pool))
  result = true

const
  # what `IntegerKind` gives for a field
  OtherType = 0'i64
  Signed = 1'i64         ## 2 for an unsigned integer
  IntegerKind = "_Generic($1, signed char: 1, short: 1, int: 1, long: 1, long long: 1, unsigned char: 2, " &
                "unsigned short: 2, unsigned: 2, unsigned long: 2, unsigned long long: 2, default: 0)"
  AnswersPerField = 3

type FieldAnswer = object
  offset, size: int
  kind: int64

proc structQuestion(name, header: string; fields: seq[string]): Question =
  result = Question(name: name, header: header, text: "sizeof(" & name & "), _Alignof(" & name & ")",
                    count: 2 + AnswersPerField * fields.len)
  for f in fields:
    let place = "((" & name & " *)0)->" & f
    result.text.add ", __builtin_offsetof(" & name & ", " & f & "), sizeof(" & place & "), " &
      IntegerKind.replace("$1", place)

proc fieldAnswer(a: Answer; i: int): FieldAnswer =
  ## Of the field `i` in the order of `structQuestion`.
  let at = 2 + i * AnswersPerField
  result = FieldAnswer(offset: int(a.values[at]), size: int(a.values[at + 1]), kind: a.values[at + 2])

proc setFields(l: var Layout; o: var ObjLayout; body: Cursor; name: string; a: Answer) =
  ## With the layout that the C compiler gave.
  o.size = int(a.values[0])
  o.align = int(a.values[1])
  var n = sub(body)
  if body.typeKind == ObjectT: skip n
  var i = 0
  while n.hasMore:
    let d = takeFieldDecl(n)
    let inC = fieldAnswer(a, i)
    inc i
    var f = FieldInfo(sym: symId(d.name, l.prog.pool), typ: d.typ, offset: inC.offset, bitPos: 0, bitWidth: 0)
    let declared = typeInfo(l, d.typ)
    if declared.class in {IntT, UIntT} and inC.kind != OtherType:
      # C converts between integers, so a wrong size or sign in the declaration does no harm there
      let class = if inC.kind == Signed: IntT else: UIntT
      if declared.class != class or declared.size != inC.size:
        f.typ = suffixType(l, (if class == IntT: "i" else: "u") & $(inC.size * 8))
    elif declared.class == UnknownT:
      o.problem = whyUnknown(l, d.typ)
      return
    elif declared.size != inC.size and declared.class != FlexT:
      o.problem = "field " & symName(l.prog, f.sym) & " of " & name & " has " & $inC.size & " bytes in C and " &
        $declared.size & " in the declaration"
      return
    o.fields.add f
  o.known = true

proc askedObject(l: var Layout; body, pragmas: Cursor): ObjLayout =
  result = emptyLayout()
  let name = pragmaText(l.prog, pragmas, ImportcP)
  let header = pragmaText(l.prog, pragmas, HeaderP)
  var fields: seq[string] = @[]
  if header.len == 0: result.problem = "the declaration of " & name & " needs the pragma `header`"
  elif not fieldNames(l.prog, body, fields): result.problem = name & " may only have simple fields in its declaration"
  else:
    let a = l.prog.answers.answerTo(structQuestion(name, header, fields))
    if a.values.len == 0:
      result.problem = "the C compiler cannot tell the layout of " & name & " in " & header & ": " & a.problem
    else: setFields l, result, body, name, a

proc importedObject(l: Layout; body, pragmas: Cursor): ObjLayout =
  ## Unknown when a field is missing in `cStruct`.
  result = emptyLayout()
  var c = CStruct(name: "", size: 0, align: 1, fields: @[])
  if not cStruct(pragmaText(l.prog, pragmas, ImportcP), c) or body.typeKind != ObjectT: return
  var n = sub(body)
  skip n
  while n.hasMore:
    if n.substructureKind != FldU: return
    let d = takeFieldDecl(n)
    let s = symId(d.name, l.prog.pool)
    var found = false
    for f in c.fields:
      if f.name == l.prog.pool.symBasename(s):
        found = true
        result.fields.add FieldInfo(sym: s, typ: d.typ, offset: f.offset, bitPos: 0, bitWidth: 0)
    if not found: return
  result.size = c.size
  result.align = c.align
  result.known = true

proc placedObject(l: Layout; body: Cursor; placed: PlacedObject): ObjLayout =
  ## The layout that `crecords.nim` computed.
  result = emptyLayout()
  result.known = true
  result.size = placed.size
  result.align = placed.align
  var n = sub(body)
  if body.typeKind == ObjectT: skip n
  for at in placed.fields:
    let d = takeFieldDecl(n)
    result.fields.add FieldInfo(sym: symId(d.name, l.prog.pool), typ: d.typ, offset: at.bit div 8,
                                bitPos: at.bit mod 8, bitWidth: at.width)

proc computeObject(l: var Layout; body, pragmas: Cursor): ObjLayout =
  var placed = PlacedObject(size: 0, align: 1, fields: @[])
  if findPlaced(l.prog, body, placed): return placedObject(l, body, placed)
  if hasPragma(pragmas, HeaderP) or hasPragma(pragmas, NodeclP):
    result = importedObject(l, body, pragmas)
    if not result.known: result = askedObject(l, body, pragmas)
    return
  result = emptyLayout()
  result.known = true
  if hasPragma(pragmas, VectorP):
    result.known = false
    return
  let packed = hasPragma(pragmas, PackedP)
  let p = placeBody(l, result, body, packed)
  result.size = finish(p)
  result.align = p.align

proc unknown(typ: Cursor): TypeInfo = TypeInfo(class: UnknownT, size: -1, align: 1, typ: typ)

proc scalar(class: TypeClass; size: int; typ: Cursor): TypeInfo =
  TypeInfo(class: class, size: size, align: size, typ: typ)

proc atomImport(l: Layout; atom: Cursor): string =
  ## The C name in `(f 64 (importc "long double"))`, or "".
  result = ""
  var n = sub(atom)
  while n.hasMore:
    if n.pragmaKind == ImportcP:
      let name = sub(n)
      if name.hasMore and name.kind == StrLit: return strVal(name, l.prog.pool)
    skip n

proc number(l: Layout; class: TypeClass; t: Cursor): TypeInfo =
  let n = sub(t)
  if not n.hasMore or n.kind != IntLit: return unknown(t)
  let bits = intVal(n)
  if class == FloatT and atomImport(l, t) == "long double": return scalar(class, LongDoubleSize, t)
  case bits
  of -1'i64: result = scalar(class, 8, t)
  of 8'i64, 16'i64, 32'i64, 64'i64: result = scalar(class, int(bits) div 8, t)
  else: result = unknown(t)

proc arrayInfo(l: var Layout; t: Cursor): TypeInfo =
  var n = sub(t)
  let elem = typeInfo(l, n)
  skip n
  let len = lengthOf(n)
  if elem.class != UnknownT and len >= 0: TypeInfo(class: ArrayT, size: elem.size * len, align: elem.align, typ: t)
  else: unknown(t)

proc bodyInfo(l: var Layout; t, pragmas: Cursor): TypeInfo =
  ## `t` is not a name, `pragmas` are those of its declaration or a nil cursor.
  if t.stmtKind == ProcS: return scalar(ProcT, 8, t)
  case t.typeKind
  of IT: result = number(l, IntT, t)
  of UT: result = number(l, UIntT, t)
  of FT: result = number(l, FloatT, t)
  of CT: result = number(l, CharT, t)
  of LengType.BoolT: result = scalar(TypeClass.BoolT, 1, t)
  of LengType.VoidT: result = TypeInfo(class: TypeClass.VoidT, size: 0, align: 1, typ: t)
  of LengType.PtrT, AptrT: result = scalar(TypeClass.PtrT, 8, t)
  of ProctypeT, ParamsT: result = scalar(ProcT, 8, t)
  of FlexarrayT:
    let elem = typeInfo(l, sub(t))
    result = if elem.class == UnknownT: unknown(t)
             else: TypeInfo(class: FlexT, size: 0, align: elem.align, typ: t)
  of LengType.ArrayT: result = arrayInfo(l, t)
  of EnumT:
    result = typeInfo(l, sub(t))
    result.typ = t
  of ObjectT, UnionT:
    let o = computeObject(l, t, pragmas)
    l.objects[t.toUniqueId] = o
    l.keepAlive.add t
    result = if o.known: TypeInfo(class: AggT, size: o.size, align: o.align, typ: t) else: unknown(t)
  of VarargsT, NoType: result = unknown(t)

proc namedInfo(l: var Layout; name: Cursor): TypeInfo =
  let d = findDecl(l.prog, symId(name, l.prog.pool))
  if cursorIsNil(d) or d.stmtKind != TypeS: return unknown(name)
  let decl = asTypeDecl(d)
  if decl.body.kind == Symbol: typeInfo(l, decl.body)
  else: bodyInfo(l, decl.body, decl.pragmas)

const
  NotAsked = -2      ## `size` of a type that is not in the table yet
  Asking = -3        ## and of one whose parts are looked at
  MaxTypeDepth = 4000    ## more than a declaration has levels

proc notAsked(): TypeInfo = TypeInfo(class: UnknownT, size: NotAsked, align: 1, typ: default(Cursor))

proc typeInfo*(l: var Layout; typ: Cursor): TypeInfo =
  ## Size, alignment and kind of a type. `size` is -1 for `UnknownT`.
  if typ.kind == Symbol or typ.kind == SymbolDef:
    let s = symId(typ, l.prog.pool)
    result = l.named.getOrDefault(s, notAsked())
    if result.size == Asking:
      let at = posOf(l.prog, findDecl(l.prog, s))
      inputError (if at.file.len > 0: at.file & "(" & $at.line & ", " & $at.col & "): " else: "") & "the type " &
        shown(symName(l.prog, s)) & " contains itself, it can only contain a pointer to itself"
    if result.size != NotAsked: return
    l.named[s] = TypeInfo(class: UnknownT, size: Asking, align: 1, typ: default(Cursor))
    result = namedInfo(l, typ)
    l.named[s] = result
  else:
    let key = typ.toUniqueId
    result = l.inPlace.getOrDefault(key, notAsked())
    if result.size != NotAsked: return
    result = bodyInfo(l, typ, default(Cursor))
    l.inPlace[key] = result
    l.keepAlive.add typ

proc whyUnknown*(l: var Layout; typ: Cursor): string =
  ## For a message about a type of the class `UnknownT`, "" if there is nothing to say.
  result = ""
  let t = resolve(l, typ)
  if cursorIsNil(t) or t.kind != TagLit: return
  if t.typeKind in {ObjectT, UnionT}: result = l.objects.getOrDefault(t.toUniqueId, emptyLayout()).problem
  elif t.typeKind == LengType.ArrayT: result = whyUnknown(l, sub(t))

proc constantQuestion(l: var Layout; decl: Cursor; why: var string): Question =
  ## Without text if there is none, then `why` has the reason. The width of a bit-field has to be a number, so the C
  ## compiler rejects a string or another address. Only the linker knows its value, the object file has 0 there.
  let info = typeInfo(l, varType(l, decl, initTable[SymId, Cursor]()))
  let cast1 = case info.class
    of IntT: "(__INT" & $(info.size * 8) & "_TYPE__)"
    of UIntT, CharT: "(__UINT" & $(info.size * 8) & "_TYPE__)"
    of TypeClass.BoolT: "(_Bool)"
    of TypeClass.PtrT, ProcT: "(__UINTPTR_TYPE__)"
    else: ""
  let pragmas = pragmasOf(decl)
  let name = pragmaText(l.prog, pragmas, ImportcP)
  result = Question(name: name, header: pragmaText(l.prog, pragmas, HeaderP), text: "", count: 1)
  if result.header.len == 0: why = "the declaration needs the pragma `header`"
  elif info.class == FloatT: why = "values of a floating-point type cannot be read from a header"
  elif cast1.len == 0: why = "only integers, enums, bools, chars and pointers can be read from a header"
  else:
    let value = "(unsigned long long)" & cast1 & "(" & name & ")"
    result.text = value & " + 0 * sizeof(struct { int number : " & value & " % 7 + 1; })"

proc importedConstant*(l: var Layout; decl: Cursor; value: var int64): string =
  ## Of a macro or an enum in a C header. Returns "" or why there is no value.
  result = ""
  let q = constantQuestion(l, decl, result)
  if result.len > 0: return
  let a = l.prog.answers.answerTo(q)
  if a.values.len == 0:
    result = "the C compiler gives no constant value for it"
    if not a.problem.contains("bit-field") and not a.problem.contains("integer constant expression"):   # these are of the question itself
      result.add ": " & a.problem
    return
  value = a.values[0]

proc askHeaders*(p: Program; dir: string; known: proc (name: string): bool {.nimcall.}) =
  ## Asks the C compiler about all imported structs and constants of the program that are not built in. `known` tells
  ## which constants are.
  var l = initLayout(p)
  var questions: seq[Question] = @[]
  var seen = initTable[string, bool]()
  for d in loadedDecls(p):
    var q = Question(name: "", header: "", text: "", count: 0)
    if d.stmtKind == TypeS:
      let t = asTypeDecl(d)
      let header = pragmaText(p, t.pragmas, HeaderP)
      if header.len > 0 and t.body.kind == TagLit and t.body.typeKind in {ObjectT, UnionT}:
        var fields: seq[string] = @[]
        if not importedObject(l, t.body, t.pragmas).known and fieldNames(p, t.body, fields):
          q = structQuestion(pragmaText(p, t.pragmas, ImportcP), header, fields)
    elif d.stmtKind in {GvarS, VarS, ConstS}:
      let name = pragmaText(p, pragmasOf(d), ImportcP)
      if name.len > 0 and not known(name):
        var why = ""
        q = constantQuestion(l, d, why)
    if q.text.len > 0 and not seen.hasKey(q.key):
      seen[q.key] = true
      questions.add q
  if questions.len > 0: p.answers = ask(questions, dir)

proc objectKey(l: var Layout; typ: Cursor; key: var int): bool =
  ## Finds the place in `l.objects`. A copy of the whole layout for each field would be slow.
  let t = typeInfo(l, typ)
  result = t.class == AggT
  if result:
    key = t.typ.toUniqueId
    result = l.objects.hasKey(key)

proc noField*(): FieldInfo =
  ## Before `findField`, and for something at the start of an object that is no field.
  FieldInfo(sym: NoSymId, typ: default(Cursor), offset: 0, bitPos: 0, bitWidth: 0)

proc baseType*(l: var Layout; objType: Cursor; depth: int): Cursor =
  ## The parent `depth` levels up, always at offset 0. A nil cursor when there is none.
  result = objType
  var key = 0
  for _ in 1 .. depth:
    if not objectKey(l, result, key): return default(Cursor)
    result = l.objects.getOrQuit(key).base
    if cursorIsNil(result): return

proc objectFields*(l: var Layout; objType: Cursor): seq[FieldInfo] =
  ## The own fields of an object or union in the order of the declaration, without those of its parent.
  var key = 0
  if objectKey(l, objType, key): l.objects.getOrQuit(key).fields else: @[]

proc ownField(o: ObjLayout; field: SymId; dest: var FieldInfo): bool =
  result = false
  for i in 0 ..< o.fields.len:
    if o.fields[i].sym == field:
      dest = o.fields[i]
      return true

proc findField*(l: var Layout; objType: Cursor; field: SymId; depth: int; dest: var FieldInfo): bool =
  ## The field declared `depth` parents up, counted as in `(dot X F depth)`.
  result = false
  let t = baseType(l, objType, depth)
  var key = 0
  if not cursorIsNil(t) and objectKey(l, t, key): result = ownField(l.objects.getOrQuit(key), field, dest)

proc elemType*(l: var Layout; typ: Cursor): Cursor =
  ## The element type of an array, aptr, ptr or flexarray, a nil cursor for any other type.
  result = resolve(l, typ)
  if not cursorIsNil(result):
    if result.typeKind in {LengType.ArrayT, AptrT, LengType.PtrT, FlexarrayT}: result = sub(result)
    else: result = default(Cursor)

proc arrayLen*(l: var Layout; typ: Cursor): int =
  ## The number of elements, -1 when `typ` is not an array.
  result = -1
  let t = resolve(l, typ)
  if not cursorIsNil(t) and t.typeKind == LengType.ArrayT:
    var n = sub(t)
    skip n
    result = lengthOf(n)

proc arrayBounds*(l: var Layout; objType: Cursor; depth: int; f: FieldInfo; first, last: var int;
                  isLast: var bool): bool =
  ## The bytes of the object that a pointer to the array `f` may use. Fields that share memory with it belong to them.
  ## False for no array, and for one of at most one element at the end, which stands for an array of unknown length.
  let len = arrayLen(l, f.typ)
  if len <= 0: return false
  let fields = objectFields(l, baseType(l, objType, depth))
  first = f.offset
  last = f.offset + typeInfo(l, f.typ).size
  var old = -1
  while last - first != old:
    old = last - first
    for g in fields:
      let start = g.offset + g.bitPos div 8
      let past = if g.bitWidth > 0: start + (g.bitPos mod 8 + g.bitWidth + 7) div 8
                 else: start + typeInfo(l, g.typ).size
      if start < last and past > first:
        first = min(first, start)
        last = max(last, past)
  isLast = depth == 0
  for g in fields:
    if g.offset >= last: isLast = false
  result = len > 1 or not isLast

proc flexCount(value: Cursor): int =
  ## The number of elements an initial value gives to a flexarray.
  result = 0
  if value.kind == StrLit: result = strVal(value).len + 1
  elif value.exprKind == SufC: result = flexCount(sub(value))
  elif value.exprKind == AconstrC:
    var n = sub(value)
    skip n
    while n.hasMore:
      result += (if n.substructureKind == KvU: int(intVal(sub(n))) else: 1)      # `kv`: so many elements are zero
      skip n

proc storageSize*(l: var Layout; typ, value: Cursor): int =
  ## The size of a variable with this initial value: a flexarray, or an object that ends in one, gets the
  ## elements of its value. -1 for an unknown type.
  let t = typeInfo(l, typ)
  result = t.size
  if t.class == FlexT:
    result = typeInfo(l, sub(t.typ)).size * flexCount(value)
  elif t.class == AggT and value.exprKind == OconstrC:
    var f = noField()
    var n = sub(value)
    skip n
    while n.hasMore:
      if n.substructureKind == KvU:
        var kv = sub(n)
        let name = symId(kv, l.prog.pool)
        skip kv
        if findField(l, typ, name, 0, f) and typeInfo(l, f.typ).class == FlexT:
          result = max(result, f.offset + typeInfo(l, elemType(l, f.typ)).size * flexCount(kv))
      skip n

proc pointerTo*(l: var Layout; typ: Cursor): Cursor =
  ## `(ptr typ)`, always the same node for the same `typ`.
  let key = typ.toUniqueId
  result = l.pointers.getOrDefault(key, default(Cursor))
  if cursorIsNil(result):
    var b = createTokenBuf(8, l.prog.pool, l.prog.tags)
    b.openTag l.prog.tags.registerTag("ptr")
    b.addSubtree typ
    b.closeTag()
    result = beginRead(b)
    l.pointers[key] = result
    l.keepAlive.add typ

proc typeOf*(l: var Layout; expr: Cursor; env: LocalTypes): Cursor

proc varType*(l: var Layout; decl: Cursor; env: LocalTypes): Cursor =
  ## The type of a `(var`, `(gvar`, `(tvar` or `(const`. The optimizer leaves out the type of some
  ## variables, it is then that of the value.
  var n = decl
  let d = takeVarDecl(n)
  if d.typ.kind == DotToken and d.value.kind != DotToken: typeOf(l, d.value, env) else: d.typ

proc symbolType(l: var Layout; s: SymId; env: LocalTypes): Cursor =
  result = env.getOrDefault(s, default(Cursor))
  if cursorIsNil(result):
    let d = findDecl(l.prog, s)
    if cursorIsNil(d): return
    case d.symKind
    of ProcY: result = d
    of GvarY, TvarY, VarY, ConstY: result = varType(l, d, env)
    of EfldY: result = enumBase(l.prog, s)
    else: result = default(Cursor)

proc returnType*(l: var Layout; callee: Cursor; env: LocalTypes): Cursor =
  ## The result type of a call. `callee` is a proc or an expression with a proc type.
  result = typeOf(l, callee, env)
  if cursorIsNil(result): return
  if result.stmtKind != ProcS:
    result = resolve(l, result)
    if cursorIsNil(result) or result.typeKind != ProctypeT: return default(Cursor)
  result = takeProcType(result).returnType

proc fieldType(l: var Layout; dot: Cursor; env: LocalTypes): Cursor =
  ## (dot X F depth)
  var n = sub(dot)
  let obj = typeOf(l, n, env)
  if cursorIsNil(obj): return obj
  skip n
  let field = symId(n, l.prog.pool)
  skip n
  let depth = if n.hasMore and n.kind == IntLit: int(intVal(n)) else: 0
  var f = noField()
  if findField(l, obj, field, depth, f): f.typ else: default(Cursor)

proc literalType(l: Layout; suf: Cursor): Cursor =
  ## (suf Literal "i32")
  var n = sub(suf)
  if n.kind == StrLit: return l.base.cstringType
  skip n
  suffixType(l, strVal(n, l.prog.pool))

proc nodeType(l: var Layout; e: Cursor; env: LocalTypes): Cursor =
  result = default(Cursor)
  case e.exprKind
  of SizeofC, AlignofC, OffsetofC: result = l.base.uintType   # size_t
  of InfC, NeginfC, NanC: result = l.base.floatType
  of TrueC, FalseC, DefinedC, AndC, OrC, NotC, EqC, NeqC, LeC, LtC, ErrvC, OvfC: result = l.base.boolType
  of CallC, InstrC: result = returnType(l, sub(e), env)
  of AtC, PatC, DerefC:
    let base = typeOf(l, sub(e), env)
    if not cursorIsNil(base): result = elemType(l, base)
  of DotC: result = fieldType(l, e, env)
  of AddrC, HaddrC:
    let t = typeOf(l, sub(e), env)
    if not cursorIsNil(t): result = pointerTo(l, t)
  of ConvC, CastC, AconstrC, OconstrC, BaseobjC, NegC, AddC, SubC, MulC, DivC, ModC, ShrC, ShlC,
     BitandC, BitorC, BitxorC, BitnotC:
    result = sub(e)
  of ParC: result = typeOf(l, sub(e), env)
  of NilC:
    let t = sub(e)
    result = if t.hasMore: t else: l.base.pointerType
  of SufC: result = literalType(l, e)
  of NoExpr:
    if e.stmtKind == OnerrS:
      var n = sub(e)
      skip n
      result = returnType(l, n, env)

proc typeOf*(l: var Layout; expr: Cursor; env: LocalTypes): Cursor =
  ## The static type of an expression, names not followed. The declaration itself for a proc.
  ## A nil cursor when it has none or refers to something that is not declared, or to itself: a variable without a type
  ## has that of its value, and the value can name the variable.
  if l.typeDepth > MaxTypeDepth: return default(Cursor)
  inc l.typeDepth
  result = case expr.kind
    of Symbol: symbolType(l, symId(expr, l.prog.pool), env)
    of IntLit: l.base.intType
    of UIntLit: l.base.uintType
    of FloatLit: l.base.floatType
    of CharLit: l.base.charType
    of StrLit: l.base.cstringType
    of TagLit: nodeType(l, expr, env)
    else: default(Cursor)
  dec l.typeDepth
