## Reads a C file after the preprocessor: declarations, statements and expressions of C11 with the extensions of GCC
## that headers and small libraries use. What it does not understand sets `problem`, and the declaration or function
## cannot be used then.

import std / strutils
import ctokens, cunit, cnodes, cliterals, cinits, cbuiltins, crecords

type
  Attributes = object
    packed: bool
    align: int            ## 0 if none is given
    vector: int           ## the size of a vector type in bytes, or 0
    mode: int             ## the size of an integer type in bytes, or 0
    isTransparent: bool
    first, last: int32    ## the priority as a constructor and as a destructor, or 0
    odd: string           ## an attribute that changes what the program does and is not supported

  Specifiers = object
    typ: TypeId
    isNamed: bool         ## the type is a name from a typedef
    isTypedef, isExtern, isStatic, isInline, isThread, isAuto: bool
    attributes: Attributes

  Declared = object
    ## What a declarator says.
    word: int32           ## 0 for a type without a name
    typ: TypeId
    token: int
    linkName: string

proc expression*(u: CUnit): NodeId
proc assignment(u: CUnit): NodeId
proc unaryExpression(u: CUnit): NodeId
proc castExpression(u: CUnit): NodeId
proc conditionalExpression(u: CUnit): NodeId
proc specifiers(u: CUnit; s: var Specifiers)
proc declarator(u: CUnit; base: TypeId; d: var Declared): TypeId
proc compound(u: CUnit; opensNames: bool): NodeId
proc declaration(u: CUnit; isFile: bool): NodeId
proc initializer(u: CUnit): NodeId

# Tokens

proc now(u: CUnit): Token {.inline.} = u.w.tokens[u.pos]
proc peek(u: CUnit; n: int): Token = u.w.tokens[min(u.pos + n, u.w.tokens.len - 1)]
proc word(u: CUnit): Word {.inline.} = knownWord(u.now)
proc atEnd(u: CUnit): bool {.inline.} = u.now.kind == EndToken

proc advance(u: CUnit) {.inline.} =
  if u.pos < u.w.tokens.len - 1: inc u.pos

proc accept(u: CUnit; w: Word): bool =
  result = isWord(u.now, w)
  if result: u.advance

proc expect(u: CUnit; w: Word) =
  if not u.accept(w):
    u.fail(if u.atEnd: "the end of the file, \"" & $w & "\" is missing"
           else: "\"" & u.text(u.now.word) & "\" where \"" & $w & "\" is expected")

proc setPack(u: CUnit; pragma: string) =
  ## `(1)`, `()`, `(push, 1)`, `(push)`, `(push, name, 1)`, `(pop)` or `(pop, name)`. GCC ignores what it does not know.
  var parts: seq[string] = @[]
  for part in pragma.split({' ', '\t', '(', ')', ','}):
    if part.len > 0: parts.add part
  if parts.len == 0:
    u.pack = 0
    return
  var number = -1
  let last = parts[parts.len - 1]
  if last in ["0", "1", "2", "4", "8", "16"]: number = (if last == "16": 16 else: ord(last[0]) - ord('0'))
  if parts[0] == "push":
    u.packs.add u.pack
    u.packNames.add(if parts.len > 1 and parts[1][0] notin {'0'..'9'}: parts[1] else: "")
    if number >= 0: u.pack = number
  elif parts[0] == "pop":
    var at = u.packs.len - 1
    if parts.len > 1:
      while at >= 0 and u.packNames[at] != parts[1]: dec at
    if at >= 0:
      u.pack = u.packs[at]
      u.packs.shrink at
      u.packNames.shrink at
  elif number >= 0 and parts.len == 1: u.pack = number

proc packPragma(u: CUnit) =
  u.setPack u.text(u.now.word)
  u.advance

proc skipBalanced(u: CUnit) =
  ## From `(`, `[` or `{` to behind its other half.
  var depth = 0
  while not u.atEnd:
    let w = u.word
    if w in {LParen, LBracket, LBrace}: inc depth
    elif w in {RParen, RBracket, RBrace}: dec depth
    u.advance
    if depth == 0: return
  u.fail "the end of the file inside of brackets"

proc isTypeName(u: CUnit; t: Token): bool =
  if t.kind != NameToken: return false
  case knownWord(t)
  of CharW, ConstW, DoubleW, EnumW, FloatW, IntW, LongW, RestrictW, ShortW, SignedW, StructW, UnionW, UnsignedW, VoidW,
     VolatileW, AtomicW, BoolW, ComplexW, TypeofW, AttributeW, Int128W: result = true
  of NoWord:
    let n = u.meaningOf(t.word)
    result = n != 0'i32 and u.names[int(n)].kind == TypeName
  else: result = false

proc startsDeclaration(u: CUnit): bool =
  if u.word in {AutoW, ExternW, InlineW, RegisterW, StaticW, TypedefW, AlignasW, NoreturnW, StaticAssertW,
                ThreadLocalW, AttributeW}: return true
  result = u.isTypeName(u.now) or u.text(u.now.word) == "__auto_type"
  # `T: ...` is a label also if T is a type
  if result and isWord(u.peek(1), Colon) and u.word == NoWord: result = false

proc constant(u: CUnit; typ: var TypeId): int64 =
  ## An expression that has to be an integer constant, and its type.
  let at = u.pos
  let n = u.value(u.conditionalExpression)
  typ = u.typeOf(n)
  result = 0'i64
  if u.isNumber(n): result = u.nodes[int(n)].val
  elif u.nodeKind(n) == OddN: u.fail u.texts[int(u.nodes[int(n)].val)], at
  else: u.fail "a constant that lengi cannot compute", at

proc constant*(u: CUnit): int64 =
  var typ = NoType
  result = u.constant(typ)

# Attributes and other things around a declaration

const LastPriority = 65537'i32      ## of a constructor without a number, the others begin at 1

proc attribute(u: CUnit; a: var Attributes) =
  ## One in `__attribute__((...))`.
  let name = u.text(u.now.word)
  u.advance
  var arg = -1
  if u.word == LParen:
    arg = u.pos + 1
    u.skipBalanced
  let stop = u.pos
  var plain = name
  if plain.len > 4 and plain[0] == '_' and plain[plain.len - 1] == '_': plain = plain.substr(2, plain.len - 3)
  case plain
  of "packed": a.packed = true
  of "aligned", "vector_size":
    var n = 16
    if arg >= 0:
      u.pos = arg
      n = int(u.constant)
      if not u.failed: u.pos = stop
    if plain == "aligned": a.align = max(a.align, n) else: a.vector = n
    if plain == "aligned" and a.align > 1 shl 28: u.fail "this alignment"
  of "mode":
    let wanted = if arg >= 0: u.text(u.w.tokens[arg].word) else: ""
    case wanted
    of "QI", "__QI__", "byte", "__byte__": a.mode = 1
    of "HI", "__HI__": a.mode = 2
    of "SI", "__SI__": a.mode = 4
    of "DI", "__DI__", "word", "__word__", "pointer", "__pointer__": a.mode = 8
    else: a.odd = "the mode " & wanted
  of "constructor", "destructor":
    var priority = LastPriority
    if arg >= 0 and u.w.tokens[arg].kind != NameToken and not isWord(u.w.tokens[arg], RParen):
      u.pos = arg
      priority = int32(min(max(u.constant, 0'i64), 65535'i64)) + 1'i32
      if not u.failed: u.pos = stop
    if plain == "constructor": a.first = priority else: a.last = priority
  of "transparent_union": a.isTransparent = true
  of "cleanup", "alias", "ifunc", "weakref", "weak", "scalar_storage_order", "ms_struct":
    a.odd = "the attribute " & plain
  else: discard

proc attributes(u: CUnit; a: var Attributes) =
  while u.accept(AttributeW):
    u.expect LParen
    u.expect LParen
    while not u.atEnd and u.word != RParen:
      if not u.accept(Comma): attribute u, a
    u.expect RParen
    u.expect RParen

proc textValue(u: CUnit): string =
  ## Texts next to each other as bytes.
  result = ""
  while u.now.kind == TextToken:
    var elements: seq[int32] = @[]
    decode u.text(u.now.word), elements, false
    for e in elements: result.add char(uint8(e and 0xff'i32))
    u.advance

proc afterDeclarator(u: CUnit; d: var Declared; a: var Attributes) =
  ## `asm("name")` and attributes.
  while true:
    if u.word == AsmW:
      u.advance
      u.expect LParen
      d.linkName = u.textValue
      when defined(macosx):     # there symbols begin with `_`, and versions of a function end with `$NAME`
        if d.linkName.startsWith("_"): d.linkName = d.linkName.substr(1)
        let version = d.linkName.find('$')
        if version > 0: d.linkName = d.linkName.substr(0, version - 1)
      u.expect RParen
    elif u.word == AttributeW: u.attributes a
    else: return

# Types

proc withMode(u: CUnit; typ: TypeId; mode: int): TypeId =
  ## `__attribute__((mode(DI)))`: the integer type with this size.
  if u.kindOf(typ) != IntC:
    u.fail "the attribute mode of a type that is no integer"
    return typ
  let isSigned = u.isSigned(typ)
  result = case mode
           of 1: (if isSigned: ScharT else: UcharT)
           of 2: (if isSigned: ShortT else: UshortT)
           of 4: (if isSigned: IntT else: UintT)
           else: (if isSigned: LongT else: UlongT)

proc structFields(u: CUnit; fields: var seq[RawField]) =
  while not u.atEnd and u.word != RBrace:
    if u.word == StaticAssertW:
      discard u.declaration(false)
      continue
    if u.accept(Semicolon): continue
    if u.now.kind == PackToken:
      u.packPragma
      continue
    var s = default(Specifiers)
    u.specifiers s
    if u.word == Semicolon:     # a struct or union without a name and a tag, anything else is no member
      if not s.isNamed and u.kindOf(s.typ) == RecordC and u.types[int(u.plain(s.typ))].word == 0'i32:
        fields.add RawField(word: 0'i32, typ: s.typ, width: -1, align: s.attributes.align, packed: false)
      u.advance
      continue
    while not u.failed:
      var d = Declared(word: 0'i32, typ: s.typ, token: u.pos, linkName: "")
      if u.word != Colon: d.typ = u.declarator(s.typ, d)
      var f = RawField(word: d.word, typ: d.typ, width: -1, align: 0, packed: false)
      if u.accept(Colon): f.width = int(u.constant)
      var a = Attributes(packed: s.attributes.packed, align: s.attributes.align, vector: 0, mode: 0, isTransparent: false, first: 0'i32,
                         last: 0'i32, odd: "")
      u.attributes a
      f.align = a.align
      f.packed = a.packed
      if a.odd.len == 0: a.odd = s.attributes.odd
      if a.odd.len > 0: u.fail a.odd
      if a.mode == 0: a.mode = s.attributes.mode
      if a.mode > 0: f.typ = u.withMode(f.typ, a.mode)
      fields.add f
      if not u.accept(Comma): break
    u.expect Semicolon

proc recordType(u: CUnit; isUnion: bool): TypeId =
  ## Behind `struct` or `union`.
  var a = default(Attributes)
  u.attributes a
  var tag = 0'i32
  if u.now.kind == NameToken:
    tag = u.now.word
    u.advance
  let isDefinition = u.word == LBrace
  result = if tag != 0'i32: u.tagOf(tag) else: NoType
  let isHere = result != NoType and (u.scope < 0'i32 or u.isTagHere(tag, u.innerNames))
  if result == NoType or (not isHere and (isDefinition or u.word == Semicolon)) or
      (isDefinition and u.isCompleteType(result)):
    var t = blankType(RecordC, 0, 1)
    t.isUnion = isUnion
    t.isComplete = false
    t.word = tag
    t.sym = newSym(u, if tag != 0'i32: u.text(tag) else: "struct")
    result = newType(u, t)
    if tag != 0'i32: u.declareTag tag, result
  if isDefinition:
    u.advance
    var fields: seq[RawField] = @[]
    u.structFields fields
    let pack = u.pack         # GCC takes the one at the end
    u.expect RBrace
    u.attributes a
    if a.odd.len > 0: u.fail a.odd
    if not u.failed: u.placeFields result, fields, a.packed, a.align, pack

proc enumType(u: CUnit): TypeId =
  var a = default(Attributes)
  u.attributes a
  var tag = 0'i32
  if u.now.kind == NameToken:
    tag = u.now.word
    u.advance
  if u.word != LBrace:
    result = u.tagOf(tag)
    return if result == NoType: UintT else: result
  u.advance
  var next = 0'i64
  var isHuge = false           # `next` is a number from 2^63 on
  var low, high = 0'i64
  var anyHuge = false
  let first = u.names.len
  while not u.atEnd and u.word != RBrace:
    let token = u.pos
    let word = u.now.word
    if u.now.kind != NameToken: u.fail "\"" & u.text(word) & "\" in an enum"
    u.advance
    u.attributes a
    if u.accept(Assign):
      var typ = NoType
      next = u.constant(typ)
      isHuge = next < 0'i64 and not u.isSigned(typ) and u.kindOf(typ) == IntC
    var n = blankName(NumberName, word, IntT, token)
    n.value = next
    if isHuge: n.typ = UlongT
    elif next > 0x7fffffff'i64 or next < -0x80000000'i64:
      n.typ = if next <= 0xffffffff'i64 and next > 0'i64: UintT else: LongT
    u.declare word, u.newName(n)
    if isHuge: anyHuge = true
    else:
      low = min(low, next)
      high = max(high, next)
    if next == high(int64) and not isHuge:
      isHuge = true
      next = low(int64)
    else: inc next
    if not u.accept(Comma): break
  u.expect RBrace
  u.attributes a
  let isSigned = low < 0'i64
  var t = u.types[int(if isSigned: IntT else: UintT)]
  if anyHuge or low < -0x80000000'i64 or high > 0xffffffff'i64 or (isSigned and high > 0x7fffffff'i64):
    if anyHuge and isSigned: u.fail "an enum with a negative number and one from 2^63 on"
    t = u.types[int(if isSigned: LongT else: UlongT)]
    for i in first ..< u.names.len: u.names[i].typ = if isSigned: LongT else: UlongT
  elif high > 0x7fffffff'i64:
    for i in first ..< u.names.len: u.names[i].typ = UintT
  if a.packed:
    t = u.types[int(if isSigned: (if low >= -128'i64 and high < 128'i64: ScharT
                                  elif low >= -32768'i64 and high < 32768'i64: ShortT
                                  elif low >= -0x80000000'i64 and high < 0x80000000'i64: IntT
                                  else: LongT)
                    elif anyHuge: UlongT
                    elif high < 256'i64: UcharT
                    elif high < 65536'i64: UshortT
                    elif high <= 0xffffffff'i64: UintT
                    else: UlongT)]
  t.plain = NoType
  t.word = tag
  result = newType(u, t)
  if tag != 0'i32: u.declareTag tag, result

proc typeName(u: CUnit): TypeId =
  ## As in a cast.
  var s = default(Specifiers)
  u.specifiers s
  var d = Declared(word: 0'i32, typ: s.typ, token: u.pos, linkName: "")
  result = u.declarator(s.typ, d)
  if d.word != 0'i32: u.fail "a name in a type"

proc typeofType(u: CUnit): TypeId =
  u.expect LParen
  if u.isTypeName(u.now): result = u.typeName
  else: result = u.typeOf(u.expression)
  u.expect RParen

type
  Counts = object
    longs, shorts, signs, unsigneds, chars, ints, floats, doubles, voids, bools, complexes: int

proc basicType(u: CUnit; c: Counts): TypeId =
  let isUnsigned = c.unsigneds > 0
  if c.complexes > 0: return u.oddType("_Complex", 16, 8)
  if c.voids > 0: return VoidT
  if c.bools > 0: return BoolT
  if c.floats > 0: return FloatT
  if c.doubles > 0: return if c.longs > 0: LongDoubleT else: DoubleT
  if c.chars > 0: return if isUnsigned: UcharT elif c.signs > 0: ScharT else: CharT
  if c.shorts > 0: return if isUnsigned: UshortT else: ShortT
  if c.longs == 1: return if isUnsigned: UlongT else: LongT
  if c.longs > 1: return if isUnsigned: UlongLongT else: LongLongT
  result = if isUnsigned: UintT else: IntT

proc specifiers(u: CUnit; s: var Specifiers) =
  u.enter
  defer: u.leave
  var c = default(Counts)
  var quals: set[Qualifier] = {}
  var typ = NoType
  var basic = false
  while not u.atEnd:
    let w = u.word
    let given = typ != NoType or basic
    case w
    of TypedefW: s.isTypedef = true
    of ExternW: s.isExtern = true
    of StaticW: s.isStatic = true
    of InlineW: s.isInline = true
    of ThreadLocalW: s.isThread = true
    of AutoW, RegisterW, NoreturnW, RestrictW: discard
    of ConstW: quals.incl ConstQ
    of VolatileW: quals.incl VolatileQ
    of AttributeW:
      u.attributes s.attributes
      continue
    of AlignasW:
      u.advance
      u.expect LParen
      let n = if u.isTypeName(u.now): u.alignOf(u.typeName) else: int(u.constant)
      s.attributes.align = max(s.attributes.align, n)
      u.expect RParen
      continue
    of AtomicW:
      quals.incl AtomicQ
      if isWord(u.peek(1), LParen):
        u.advance
        u.advance
        typ = u.typeName
        u.expect RParen
        continue
    of StructW, UnionW:
      if given: break
      u.advance
      typ = u.recordType(w == UnionW)
      continue
    of EnumW:
      if given: break
      u.advance
      typ = u.enumType
      continue
    of TypeofW:
      if given: break
      u.advance
      typ = u.typeofType
      continue
    of Int128W:
      if typ != NoType: break
      u.advance
      typ = Int128T
      continue
    of VoidW: inc c.voids
    of BoolW: inc c.bools
    of CharW: inc c.chars
    of ShortW: inc c.shorts
    of IntW: inc c.ints
    of LongW: inc c.longs
    of FloatW: inc c.floats
    of DoubleW: inc c.doubles
    of SignedW: inc c.signs
    of UnsignedW: inc c.unsigneds
    of ComplexW: inc c.complexes
    else:
      if given: break
      if u.now.kind == NameToken and u.text(u.now.word) == "__auto_type":
        s.isAuto = true
        typ = IntT
      elif u.isTypeName(u.now):
        typ = u.names[int(u.meaningOf(u.now.word))].typ
        s.isNamed = true
      else: break
      u.advance
      continue
    if w in {VoidW, BoolW, CharW, ShortW, IntW, LongW, FloatW, DoubleW, SignedW, UnsignedW, ComplexW}: basic = true
    u.advance
  if basic and typ != NoType and u.plain(typ) == Int128T:
    if c.unsigneds > 0: typ = Uint128T
  elif typ == NoType:
    if not basic and not u.failed and u.now.kind == NameToken and u.word == NoWord and
        (u.peek(1).kind == NameToken or isWord(u.peek(1), Star)):
      u.fail "the unknown type " & u.text(u.now.word)
    let isOld = u.scope < 0'i32 and u.now.kind == NameToken and isWord(u.peek(1), LParen)    # `main() {`
    if not basic and not (s.isStatic or s.isExtern or s.isInline or quals != {} or isOld) and not u.failed:
      u.fail(if u.now.kind == NameToken: "the unknown type " & u.text(u.now.word)
             else: "\"" & u.text(u.now.word) & "\" where a declaration is expected")
    typ = u.basicType(c)
  if s.attributes.vector > 0:
    typ = u.vectorOf(typ, s.attributes.vector)
    s.attributes.vector = 0
  s.typ = if quals != {}: u.qualified(typ, quals) else: typ

proc parameters(u: CUnit; elem: TypeId): TypeId =
  ## Behind the `(` of a function type.
  var t = blankType(FunctionC, 1, 1)
  t.elem = elem
  let mark = u.openNames
  if u.accept(RParen):
    t.hasPrototype = false
    return newType(u, t)
  if u.word == VoidW and isWord(u.peek(1), RParen):
    u.advance
    u.advance
    return newType(u, t)
  if u.now.kind == NameToken and not u.isTypeName(u.now) and u.word == NoWord:   # `int f(a, b) int a, b; {...}`
    t.hasPrototype = false
    while not u.failed:
      t.params.add IntT
      t.paramWords.add u.now.word
      u.advance
      if not u.accept(Comma): break
    u.expect RParen
    return newType(u, t)
  while not u.failed:
    if u.accept(Ellipsis):
      t.isVariadic = true
      break
    var s = default(Specifiers)
    u.specifiers s
    var d = Declared(word: 0'i32, typ: s.typ, token: u.pos, linkName: "")
    var typ = u.declarator(s.typ, d)
    u.attributes s.attributes
    if t.params.len == 0 and d.word == 0'i32 and u.kindOf(typ) == VoidC and u.word == RParen: break
    if u.isVariableArray(typ) and u.nodes[int(u.types[int(u.plain(typ))].length)].emits: u.fail "this parameter"
    if u.kindOf(typ) == ArrayC: typ = u.pointerTo(u.elemOf(typ))
    elif u.kindOf(typ) == FunctionC: typ = u.pointerTo(typ)
    elif u.kindOf(typ) == RecordC and u.types[int(u.plain(typ))].isTransparent:
      typ = u.types[int(u.plain(typ))].fields[0].typ       # a call may give a value for any field, all are pointers
    t.params.add typ
    t.paramWords.add d.word
    # the length of a later array may use it
    if d.word != 0'i32: u.declare d.word, u.newName(blankName(VariableName, d.word, typ, d.token))
    if not u.accept(Comma): break
  u.expect RParen
  result = newType(u, t)
  u.keepParameterNames mark, result
  u.closeNames mark

proc arraySuffix(u: CUnit; base: TypeId): TypeId

proc typeSuffix(u: CUnit; base: TypeId): TypeId =
  if u.accept(LParen): result = u.parameters(base)
  elif u.accept(LBracket): result = u.arraySuffix(base)
  else: result = base

proc arraySuffix(u: CUnit; base: TypeId): TypeId =
  while u.accept(StaticW) or u.accept(ConstW) or u.accept(RestrictW) or u.accept(VolatileW): discard
  var count = -1
  var length = 0'i32
  if u.word == Star and isWord(u.peek(1), RBracket): u.advance
  elif u.word != RBracket:
    let n = u.promoted(u.value(u.assignment), u.pos)
    if u.isNumber(n): count = int(u.nodes[int(n)].val)
    elif u.nodeKind(n) == OddN: u.fail u.texts[int(u.nodes[int(n)].val)]
    else: length = n
  u.expect RBracket
  let elem = u.typeSuffix(base)
  if not u.failed and u.kindOf(elem) == ArrayC and not u.isVariableArray(elem) and not u.isCompleteType(elem):
    u.fail "an array of arrays without a length"
  if u.failed: return base
  if u.isVariableArray(elem) and count >= 0:
    length = u.numberNode(int64(count), IntT, u.pos)
    count = -1
  result = u.arrayOf(elem, count)
  if length != 0'i32: u.types[int(result)].length = length

proc declarator(u: CUnit; base: TypeId; d: var Declared): TypeId =
  u.enter
  defer: u.leave
  var typ = base
  var a = default(Attributes)
  u.attributes a
  while u.accept(Star):
    typ = u.pointerTo(typ)
    while true:
      if u.accept(ConstW): typ = u.qualified(typ, {ConstQ})
      elif u.accept(VolatileW): typ = u.qualified(typ, {VolatileQ})
      elif u.accept(AtomicW): typ = u.qualified(typ, {AtomicQ})
      elif u.accept(RestrictW): discard
      elif u.word == AttributeW: u.attributes a
      else: break
  if a.align > 0:         # `int *__attribute__((aligned(16))) p`
    typ = u.alignedType(typ, a.align)
    a.align = 0
  if u.word == LParen and (u.peek(1).kind == NameToken and not u.isTypeName(u.peek(1)) or
                           knownWord(u.peek(1)) in {Star, LParen, LBracket, AttributeW}):
    # `(*f)(int)`: what is behind the parentheses belongs to the type first
    let inner = u.pos + 1
    u.skipBalanced
    typ = u.typeSuffix(typ)
    if a.vector > 0: typ = u.vectorOf(typ, a.vector)
    let stop = u.pos
    if u.failed: return typ
    u.pos = inner
    result = u.declarator(typ, d)
    u.expect RParen
    if not u.failed: u.pos = stop
    return
  if u.now.kind == NameToken and (u.word == NoWord):
    d.word = u.now.word
    d.token = u.pos
    u.advance
  result = u.typeSuffix(typ)
  if u.word == AttributeW:
    let mark = u.pos
    u.attributes a
    if a.vector == 0:                  # the caller wants to see it
      u.pos = mark
      a.align = 0
  if a.vector > 0: result = u.alignedType(u.vectorOf(result, a.vector), a.align)     # `__m128i_u` asks for both

# Expressions

proc textNode(u: CUnit): NodeId =
  ## A text, or several next to each other.
  let token = u.pos
  var elements: seq[int32] = @[]
  var size = 1
  var letter = ' '
  while u.now.kind == TextToken:
    let literal = u.text(u.now.word)
    if elementSize(literal) > size:
      size = elementSize(literal)
      letter = literal[0]
    u.advance
  # a wide one makes all of them wide
  for i in token ..< u.pos: decode u.text(u.w.tokens[i].word), elements, size > 1
  result = u.textOf(elements, size, (case letter
                                     of 'L': IntT
                                     of 'u': UshortT
                                     of 'U': UintT
                                     else: CharT), token)

proc labelNamed(u: CUnit; word: int32): int32 =
  for i in 0 ..< u.labels.len:
    if u.labels[i].word == word: return int32(i)
  result = int32(u.labels.len)
  u.labels.add Label(word: word, scope: -1'i32, jumps: @[], token: int32(u.pos), sym: newSym(u, "label", true))

proc generic(u: CUnit): NodeId =
  u.expect LParen
  let token = u.pos
  let value = u.value(u.assignment)
  let t = u.plain(u.typeOf(value))
  result = 0'i32
  var other = 0'i32
  while u.accept(Comma):
    if u.accept(DefaultW):
      u.expect Colon
      other = u.assignment
    else:
      let choice = u.typeName
      u.expect Colon
      let n = u.assignment
      if result == 0'i32 and u.sameType(choice, t, false): result = n
  u.expect RParen
  if result == 0'i32: result = other
  if result == 0'i32:
    u.fail "a _Generic without a choice for this type"
    result = u.numberNode(0'i64, IntT, u.pos)
  if u.hasBitType(value): result = u.oddNode("a _Generic of a bit field", u.typeOf(result), token)

proc offsetPath(u: CUnit; typ: TypeId; token: int): NodeId =
  ## `.name[1].other` of `offsetof`, without the first dot.
  let zero = u.numberNode(0'i64, u.pointerTo(typ), token)
  var place = u.deref(zero, token)
  place = u.member(place, u.now.word, token)
  u.advance
  while not u.failed:
    if u.accept(DotW):
      place = u.member(place, u.now.word, token)
      u.advance
    elif u.accept(LBracket):
      place = u.index(place, u.expression, token)
      u.expect RBracket
    else: break
  if u.failed: return zero
  result = u.convert(u.addressOf(place, token), UlongT, token)

proc typedBuiltin(u: CUnit; name: string; token: int): NodeId =
  ## The built-in functions with a type as an argument, 0 for any other. The name is behind.
  result = 0'i32
  case name
  of "__builtin_offsetof":
    u.expect LParen
    let t = u.typeName
    u.expect Comma
    result = u.offsetPath(t, token)
    u.expect RParen
  of "__builtin_va_arg":
    u.expect LParen
    let list = u.vaList(u.assignment, token)
    u.expect Comma
    let t = u.typeName
    u.expect RParen
    if u.isScalarType(t) or u.kindOf(t) == RecordC: result = u.add(VaArgN, u.plain(t), token, list)
    else: result = u.oddNode("va_arg with " & u.describe(t), u.plain(t), token)
  of "__builtin_types_compatible_p":
    u.expect LParen
    let a = u.typeName
    u.expect Comma
    let b = u.typeName
    u.expect RParen
    result = u.numberNode(int64(ord(u.sameType(a, b))), IntT, token)
  of "__builtin_choose_expr":
    u.expect LParen
    let choice = u.constant
    u.expect Comma
    let a = u.assignment
    u.expect Comma
    let b = u.assignment
    u.expect RParen
    result = if choice != 0'i64: a else: b
  else: discard

proc arguments(u: CUnit): seq[NodeId] =
  ## Behind the `(` of a call.
  result = @[]
  if u.accept(RParen): return
  while not u.failed:
    result.add u.assignment
    if not u.accept(Comma): break
  u.expect RParen

proc nameExpression(u: CUnit): NodeId =
  let token = u.pos
  let word = u.now.word
  let name = u.text(word)
  u.advance
  let meaning = u.meaningOf(word)
  if meaning != 0'i32:
    case u.names[int(meaning)].kind
    of NumberName: return u.numberNode(u.names[int(meaning)].value, u.names[int(meaning)].typ, token)
    of TypeName: u.fail "the type " & name & " in an expression", token
    else:
      let isBuiltin = name == "alloca" and u.word == LParen and not u.names[int(meaning)].isDefined
      if not isBuiltin: return u.nameNode(meaning, token)
  if name == "__func__" or name == "__FUNCTION__" or name == "__PRETTY_FUNCTION__":
    var elements: seq[int32] = @[]
    if u.function >= 0'i32:
      for c in u.text(u.names[int(u.function)].word): elements.add int32(ord(c))
    return u.textOf(elements, 1, CharT, token)
  if u.word == LParen:
    result = u.typedBuiltin(name, token)
    if result != 0'i32 or u.failed: return
    if isBuiltin(name) or name == "alloca":
      u.advance
      let args = u.arguments
      if u.failed: return 0'i32
      result = u.builtinCall((if name == "alloca": "__builtin_alloca" else: name), args, token)
      if result != 0'i32: return
      return u.oddNode("the built-in function " & name, IntT, token)
    # a call without a declaration
    var t = blankType(FunctionC, 1, 1)
    t.elem = IntT
    t.hasPrototype = false
    return u.nameNode(u.functionNamed(word, newType(u, t), token), token)
  u.fail "the unknown name " & name & u.whyUnknown(word), token
  result = u.numberNode(0'i64, IntT, token)

proc statementExpression(u: CUnit; token: int): NodeId =
  ## Behind the `(` of `({ ... })`.
  let body = u.compound(true)
  u.expect RParen
  var last = u.nodes[int(body)].a
  while last != 0'i32 and u.nodes[int(last)].next != 0'i32: last = u.nodes[int(last)].next
  var typ = VoidT
  if last != 0'i32 and u.nodeKind(last) == ExprS:
    let v = u.value(u.nodes[int(last)].a)
    u.nodes[int(last)].a = v
    typ = u.plain(u.typeOf(v))
  else: last = 0'i32
  result = u.add(BlockN, typ, token, body)
  u.nodes[int(result)].b = last

proc compoundLiteral(u: CUnit; typ: TypeId; token: int): NodeId =
  ## At the `{` behind the type.
  let raw = u.initializer
  if u.failed: return raw
  var t = typ
  let first = u.initialValue(t, raw)
  if u.scope < 0'i32:
    let n = u.hiddenGlobal(t, token)
    u.names[int(n)].initial = first
    return u.nameNode(n, token)
  let n = u.newLocal(0'i32, "literal", t, token)
  u.blocks[int(u.scope)].hoisted.add n
  result = u.add(CompoundN, t, token, first, val = int64(n))

proc primary(u: CUnit): NodeId =
  let token = u.pos
  let t = u.now
  case t.kind
  of NumberToken:
    u.advance
    result = u.literalNumber(u.text(t.word), token)
  of CharToken:
    u.advance
    result = u.literalChar(u.text(t.word), token)
  of TextToken: result = u.textNode
  of NameToken:
    if u.word == GenericW:
      u.advance
      result = u.generic
    elif u.word != NoWord:
      u.fail "\"" & u.text(t.word) & "\" in an expression"
      result = u.numberNode(0'i64, IntT, token)
    else: result = u.nameExpression
  else:
    if u.accept(LParen):
      if u.word == LBrace: return u.statementExpression(token)
      result = u.expression
      u.expect RParen
    else:
      u.fail(if u.atEnd: "the end of the file in an expression" else: "\"" & u.text(t.word) & "\" in an expression")
      result = u.numberNode(0'i64, IntT, token)

proc postfix(u: CUnit; start: NodeId): NodeId =
  result = start
  while not u.failed:
    let token = u.pos
    case u.word
    of LBracket:
      u.advance
      let i = u.expression
      u.expect RBracket
      if not u.failed: result = u.index(result, i, token)
    of LParen:
      u.advance
      let args = u.arguments
      if not u.failed: result = u.call(result, args, int(u.nodes[int(result)].token))
    of DotW, Arrow:
      let isArrow = u.word == Arrow
      u.advance
      let field = u.now.word
      if u.now.kind != NameToken: u.fail "\"" & u.text(field) & "\" as a member"
      else:
        let obj = if isArrow: u.deref(result, token) else: result
        u.advance
        if not u.failed: result = u.member(obj, field, token)
    of Inc, Dec:
      let op = if u.word == Inc: Plus else: Minus
      u.advance
      result = u.step(op, result, true, token)
    else: return

proc askedAlign(u: CUnit; n: NodeId): int =
  ## Of the declaration of a variable, 0 for anything else.
  result = 0
  if u.nodeKind(n) == NameN:
    let x = u.names[int(u.nodes[int(n)].val)]
    if x.kind == VariableName and not u.isVariableArray(x.typ): result = int(x.value)

proc sizeofExpression(u: CUnit; isAlign: bool; token: int): NodeId =
  var typ = NoType
  var place = 0'i32
  if u.word == LParen and u.isTypeName(u.peek(1)):
    u.advance
    typ = u.typeName
    u.expect RParen
    if u.word == LBrace: typ = u.typeOf(u.postfix(u.compoundLiteral(typ, token)))
  else:
    place = u.unaryExpression
    typ = u.typeOf(place)
  if u.failed: return u.numberNode(0'i64, UlongT, token)
  if u.kindOf(typ) == FunctionC and isAlign: u.fail "the alignment of a function", token
  if isAlign: return u.numberNode(int64(max(u.alignOf(typ), u.askedAlign(place))), UlongT, token)
  if u.isVariableArray(typ):
    if place != 0'i32 and u.nodeKind(place) == NameN: return u.add(SizeN, UlongT, token, place)
    return u.sizeNode(typ, token)
  if place != 0'i32 and u.nodeKind(place) == OddN and u.nodes[int(place)].a == 0'i32:
    return u.oddNode(u.texts[int(u.nodes[int(place)].val)], UlongT, token)
  if not u.isCompleteType(typ): u.fail "the size of an incomplete type", token
  if u.hasBitType(place): return u.oddNode("the size of a value of a bit field", UlongT, token)
  result = u.numberNode(int64(u.sizeOf(typ)), UlongT, token)

proc isWideField(u: CUnit; n: NodeId): bool = u.bitWidth(n) in 33 .. 63

proc wideField(u: CUnit; n: NodeId; token: int): NodeId =
  ## GCC computes with as many bits as the field has, other compilers with 64.
  u.oddNode("arithmetic with a bit field of more than 32 bits", u.typeOf(n), token)

proc labelAddress(u: CUnit; token: int): NodeId =
  ## A number stands for the address of a label, see `pointerJump` in ctoleng.nim.
  let label = u.labelNamed(u.now.word)
  if u.function < 0'i32: u.fail "the address of a label"
  u.advance
  if label notin u.pointed: u.pointed.add label
  result = u.numberNode(int64(label) + 1'i64, VoidPtrT, token)

proc unaryExpression(u: CUnit): NodeId =
  u.enter
  defer: u.leave
  let token = u.pos
  case u.word
  of Inc, Dec:
    let op = if u.word == Inc: Plus else: Minus
    u.advance
    result = u.unaryExpression
    if not u.failed: result = u.step(op, result, false, token)
  of Plus, Minus, Bang, Tilde:
    let op = u.word
    u.advance
    result = u.castExpression
    if u.failed: return
    let isWide = op != Bang and isWideField(u, result)
    result = u.unary(op, result, token)
    if isWide: result = u.wideField(result, token)
  of Star:
    u.advance
    result = u.castExpression
    if not u.failed: result = u.deref(result, token)
  of Amp:
    u.advance
    result = u.castExpression
    if not u.failed: result = u.addressOf(result, token)
  of AmpAmp:
    u.advance
    result = u.labelAddress(token)
  of SizeofW:
    u.advance
    result = u.sizeofExpression(false, token)
  of AlignofW:
    u.advance
    result = u.sizeofExpression(true, token)
  else: result = u.postfix(u.primary)

proc castExpression(u: CUnit): NodeId =
  if u.word == LParen and u.isTypeName(u.peek(1)):
    let token = u.pos
    u.advance
    let typ = u.typeName
    u.expect RParen
    if u.failed: return u.numberNode(0'i64, IntT, token)
    if u.word == LBrace: return u.postfix(u.compoundLiteral(typ, token))
    u.enter
    let v = u.castExpression
    u.leave
    if u.failed: return v
    if u.kindOf(typ) == RecordC and u.plain(typ) != u.plain(u.typeOf(v)) and u.types[int(u.plain(typ))].isUnion:
      return u.oddNode("a cast to a union", typ, token)
    # not the same node, a cast is no place
    let x = u.value(v)
    result = u.convert(x, u.plain(typ), token)
    if result == x and u.isScalarType(typ) and (u.isPlace(x) or u.bitWidth(x) > 0):
      result = u.add(CastN, u.plain(typ), token, x)
  else: result = u.unaryExpression

proc priority(w: Word): int =
  case w
  of PipePipe: 1
  of AmpAmp: 2
  of Pipe: 3
  of Caret: 4
  of Amp: 5
  of EqEq, NotEq: 6
  of Less, Greater, LessEq, GreaterEq: 7
  of ShlW, ShrW: 8
  of Plus, Minus: 9
  of Star, Slash, Percent: 10
  else: 0

proc binaryExpression(u: CUnit; lowest: int): NodeId =
  result = u.castExpression
  while not u.failed:
    let op = u.word
    let p = priority(op)
    if p < lowest or p == 0: return
    let token = u.pos
    u.advance
    let right = u.binaryExpression(p + 1)
    if u.failed: return
    if p <= 2: result = u.logic(op == AmpAmp, result, right, token)
    else:
      let a = isWideField(u, result)
      let isWide = (a and op == ShlW) or (op in {Plus, Minus, Star} and
        (a and (isWideField(u, right) or u.sizeOf(u.typeOf(right)) < 8) or
         isWideField(u, right) and u.sizeOf(u.typeOf(result)) < 8))
      result = u.binary(op, result, right, token)
      if isWide and u.isInteger(u.typeOf(result)): result = u.wideField(result, token)

proc conditionalExpression(u: CUnit): NodeId =
  u.enter
  defer: u.leave
  result = u.binaryExpression(1)
  let token = u.pos
  if u.failed or not u.accept(Question): return
  if u.word == Colon:     # `a ?: b`
    u.advance
    let no = u.conditionalExpression
    if u.failed: return
    let v = u.value(result)
    if u.nodes[int(v)].emits or u.nodes[int(v)].calls:
      var start = 0'i32
      let kept = u.keep(v, token, start)
      return u.comma(start, u.conditional(kept, u.newNode(u.nodes[int(kept)]), no, token), token)
    return u.conditional(v, u.newNode(u.nodes[int(v)]), no, token)
  let yes = u.expression
  u.expect Colon
  let no = u.conditionalExpression
  if not u.failed: result = u.conditional(result, yes, no, token)

proc operationOf(w: Word): Word =
  ## Of `+=` and so on.
  case w
  of StarAssign: Star
  of SlashAssign: Slash
  of PercentAssign: Percent
  of PlusAssign: Plus
  of MinusAssign: Minus
  of ShlAssign: ShlW
  of ShrAssign: ShrW
  of AmpAssign: Amp
  of CaretAssign: Caret
  of PipeAssign: Pipe
  else: NoWord

proc assignment(u: CUnit): NodeId =
  u.enter
  defer: u.leave
  result = u.conditionalExpression
  u.checkDepth result
  let token = u.pos
  let w = u.word
  let op = operationOf(w)
  if u.failed or (w != Assign and op == NoWord): return
  u.advance
  let right = u.assignment
  if u.failed: return
  result = if w == Assign: u.assign(result, right, token) else: u.update(op, result, right, token)

proc expression*(u: CUnit): NodeId =
  result = u.assignment
  while not u.failed and u.word == Comma:
    let token = u.pos
    u.advance
    let right = u.assignment
    if not u.failed: result = u.comma(result, right, token)
  u.checkDepth result

# Initial values

proc designators(u: CUnit): NodeId =
  ## `.name[3] =`, 0 if there are none.
  var all: seq[NodeId] = @[]
  if u.now.kind == NameToken and isWord(u.peek(1), Colon):    # `name: value`, an old form of GCC
    result = u.add(FieldD, NoType, u.pos, val = int64(u.now.word))
    u.advance
    u.advance
    return
  while not u.failed:
    let token = u.pos
    if u.accept(DotW):
      all.add u.add(FieldD, NoType, token, val = int64(u.now.word))
      u.advance
    elif u.accept(LBracket):
      let first = u.constant
      let last = if u.accept(Ellipsis): u.constant else: first
      u.expect RBracket
      let d = u.add(IndexD, NoType, token, val = first)
      let stop = u.numberNode(last, LongT, token)      # before the assignment, it can move `nodes`
      u.nodes[int(d)].c = stop
      all.add d
    else: break
  if all.len > 0: discard u.accept(Assign)
  result = u.list(all)

proc initializer(u: CUnit): NodeId =
  let token = u.pos
  if not u.accept(LBrace): return u.assignment
  u.enter
  defer: u.leave
  var items: seq[NodeId] = @[]
  while not u.failed and u.word != RBrace:
    let place = u.designators
    let v = u.initializer
    if u.failed: break
    let item = u.add(ItemN, NoType, token, v)
    u.nodes[int(item)].b = place
    items.add item
    if not u.accept(Comma): break
  u.expect RBrace
  result = u.add(ListN, NoType, token, u.list(items))

# Declarations

proc staticAssert(u: CUnit) =
  u.expect LParen
  let at = u.pos
  let holds = u.constant
  if holds == 0'i64: u.fail "a _Static_assert that does not hold", at
  if u.accept(Comma): discard u.textValue
  u.expect RParen
  u.expect Semicolon

proc oldParameters(u: CUnit; typ: TypeId) =
  ## The declarations of `int f(a, b) int a, b; {`.
  while not u.failed and u.word != LBrace:
    var s = default(Specifiers)
    u.specifiers s
    while not u.failed:
      var d = Declared(word: 0'i32, typ: s.typ, token: u.pos, linkName: "")
      var t = u.declarator(s.typ, d)
      if u.kindOf(t) == ArrayC: t = u.pointerTo(u.elemOf(t))
      for i in 0 ..< u.types[int(typ)].paramWords.len:
        if u.types[int(typ)].paramWords[i] == d.word: u.types[int(typ)].params[i] = t
      if not u.accept(Comma): break
    u.expect Semicolon

proc functionDefinition(u: CUnit; name: NameId; typ: TypeId; s: Specifiers) =
  ## At the `{`. The body is only skipped.
  u.names[int(name)].typ = typ
  u.names[int(name)].isDefined = true
  u.names[int(name)].body = int32(u.pos)
  u.names[int(name)].value = int64(u.pack)
  u.skipBalanced
  for i in int(u.names[int(name)].body) ..< (if u.failed: 0 else: u.pos):
    if u.w.tokens[i].kind == PackToken: u.setPack u.text(u.w.tokens[i].word)

proc holdLength(u: CUnit; typ: TypeId; token: int; stmts: var seq[NodeId]) =
  ## The length of a variable array is computed where the type is declared, it does not change later.
  var t = typ
  while u.kindOf(t) in {PointerC, ArrayC} and not u.isVariableArray(t): t = u.elemOf(t)
  if u.scope < 0'i32 or not u.isVariableArray(t): return
  let length = u.types[int(u.plain(t))].length
  if u.nodeKind(length) != NameN or u.names[int(u.nodes[int(length)].val)].word != 0'i32:     # not held already
    var start = 0'i32
    let kept = u.keep(length, token, start)
    if start != 0'i32: stmts.add u.add(ExprS, NoType, token, start)
    u.types[int(u.plain(t))].length = kept
  u.holdLength u.elemOf(t), token, stmts

proc localVariable(u: CUnit; d: Declared; s: Specifiers; stmts: var seq[NodeId]) =
  var typ = d.typ
  let n = u.newLocal(d.word, u.text(d.word), typ, d.token)
  if u.isVariableArray(typ):
    let size = u.newLocal(0'i32, "size", UlongT, d.token)
    u.names[int(n)].value = int64(size)
  if not s.isAuto: u.declare d.word, n
  let mark = u.nodes.len
  var first = 0'i32
  if u.accept(Assign):
    let raw = u.initializer
    if u.failed: return
    if s.isAuto: typ = u.plain(u.typeOf(u.value(raw)))
    first = u.initialValue(typ, raw)
    if u.failed: return
    u.names[int(n)].typ = typ
  if s.isAuto: u.declare d.word, n
  if not u.isCompleteType(typ) and not u.isVariableArray(typ):
    u.fail "a variable of an incomplete type", d.token
    return
  if s.attributes.align > 0 and not u.isVariableArray(typ): u.names[int(n)].value = int64(s.attributes.align)
  u.blocks[int(u.scope)].vars.add n
  var usesItself = 0'i32
  if first != 0'i32 and u.nodes[int(first)].emits:
    for i in mark ..< u.nodes.len:
      if u.nodes[i].kind == NameN and u.nodes[i].val == int64(n): usesItself = 1'i32
  stmts.add u.add(VarS, typ, d.token, first, word = usesItself, val = int64(n))

proc staticVariable(u: CUnit; d: Declared; s: Specifiers) =
  ## In a function.
  var typ = d.typ
  let n = u.hiddenGlobal(typ, d.token)
  u.names[int(n)].word = d.word
  let sym = newSym(u, u.text(d.word))
  u.names[int(n)].sym = sym
  u.names[int(n)].isThread = s.isThread
  u.names[int(n)].value = int64(s.attributes.align)
  u.declare d.word, n
  if u.accept(Assign):
    let raw = u.initializer
    if u.failed: return
    let initial = u.initialValue(typ, raw)
    u.names[int(n)].initial = initial
    u.names[int(n)].typ = typ

proc globalVariable(u: CUnit; d: Declared; s: Specifiers; isFile: bool) =
  let n = u.variableNamed(d.word, d.typ, d.token, s.isStatic, d.linkName)
  if not isFile: u.declare d.word, n
  if s.isThread: u.names[int(n)].isThread = true
  if s.attributes.align > 0: u.names[int(n)].value = int64(s.attributes.align)
  if u.accept(Assign):
    var typ = u.names[int(n)].typ
    let raw = u.initializer
    if u.failed: return
    let initial = u.initialValue(typ, raw)
    u.names[int(n)].initial = initial
    u.names[int(n)].typ = typ
    u.names[int(n)].isDefined = true
  elif not s.isExtern: u.names[int(n)].isDefined = true

proc noteCalls(u: CUnit; name: NameId; a: Attributes) =
  ## The attribute can be at any declaration of the function.
  if a.first > 0'i32:
    if u.names[int(name)].first == 0'i32: u.constructors.add name
    u.names[int(name)].first = a.first
  if a.last > 0'i32:
    if u.names[int(name)].last == 0'i32: u.destructors.add name
    u.names[int(name)].last = a.last

proc oneDeclarator(u: CUnit; all: Specifiers; isFile: bool; stmts: var seq[NodeId]; isFunction: var bool) =
  var s = all          # what is behind a declarator counts only for this one
  var d = Declared(word: 0'i32, typ: s.typ, token: u.pos, linkName: "")
  d.typ = u.declarator(s.typ, d)
  let old = u.kindOf(d.typ) == FunctionC and not u.types[int(d.typ)].hasPrototype
  u.afterDeclarator d, s.attributes
  if u.failed: return
  if d.word == 0'i32:
    u.fail "a declaration without a name"
    return
  if s.attributes.odd.len > 0 and not (s.isExtern or u.kindOf(d.typ) == FunctionC and u.word == Semicolon):
    u.fail s.attributes.odd, d.token
    return
  if s.attributes.mode > 0:
    d.typ = u.withMode(d.typ, s.attributes.mode)
    if u.failed: return
  u.holdLength d.typ, d.token, stmts
  if s.isTypedef:
    if s.attributes.isTransparent and u.kindOf(d.typ) == RecordC and u.types[int(u.plain(d.typ))].fields.len > 0:
      u.types[int(u.plain(d.typ))].isTransparent = true
    d.typ = u.alignedType(d.typ, s.attributes.align)
    let n = u.newName(blankName(TypeName, d.word, d.typ, d.token))
    u.declare d.word, n
  elif u.kindOf(d.typ) == FunctionC:
    let n = u.functionNamed(d.word, d.typ, d.token, s.isStatic, d.linkName)
    if s.isInline: u.names[int(n)].isInline = true
    u.noteCalls n, s.attributes
    if not isFile: u.declare d.word, n
    if isFile:
      if old and u.word notin {Semicolon, Comma, LBrace}: u.oldParameters d.typ
      if u.word == LBrace and not u.failed:
        u.names[int(n)].token = int32(d.token)     # reports name this place and not that of an earlier declaration
        u.functionDefinition n, d.typ, s
        isFunction = true
  elif isFile or s.isExtern: u.globalVariable d, s, isFile
  elif s.isStatic or s.isThread: u.staticVariable d, s
  else: u.localVariable d, s, stmts

proc declaration(u: CUnit; isFile: bool): NodeId =
  ## The result is the first of a list of `VarS`, or 0.
  result = 0'i32
  if u.accept(StaticAssertW):
    u.staticAssert
    return
  var s = default(Specifiers)
  u.specifiers s
  if u.accept(Semicolon) or u.failed: return
  var stmts: seq[NodeId] = @[]
  var isFunction = false
  while not u.failed:
    u.oneDeclarator s, isFile, stmts, isFunction
    if isFunction: return
    if not u.accept(Comma): break
  u.expect Semicolon
  result = u.list(stmts)

# Statements

proc openScope(u: CUnit): int32 =
  result = int32(u.blocks.len)
  u.blocks.add Block(parent: u.scope, vars: @[], hoisted: @[])
  u.scope = result

proc closeScope(u: CUnit; scope: int32) = u.scope = u.blocks[int(scope)].parent

proc caseLabel(u: CUnit; isDefault: bool): NodeId =
  let token = u.pos - 1
  if u.switches.len == 0:
    u.fail "a case outside of a switch"
    return 0'i32
  let owner = u.switches[u.switches.len - 1]
  var c = Case(lo: 0'i64, hi: 0'i64, isDefault: isDefault, label: int32(u.labels.len), owner: owner)
  if not isDefault:
    let typ = u.switchTypes[u.switchTypes.len - 1]
    c.lo = u.wrapped(u.constant, typ)
    c.hi = if u.accept(Ellipsis): u.wrapped(u.constant, typ) else: c.lo
  u.expect Colon
  u.labels.add Label(word: 0'i32, scope: u.scope, jumps: @[u.switchScopes[u.switchScopes.len - 1]], token: int32(token),
                     sym: newSym(u, "case", true))
  u.cases.add c
  result = u.add(LabelS, NoType, token, val = int64(c.label))

proc noFeatures(u: CUnit; token: int): NodeId =
  ## `asm("cpuid" : "=a"(x), ... : ...)`: all results are 0, as if the processor had nothing special. The macros for vector
  ## instructions are not defined either.
  var last = 0'i32
  result = 0'i32
  u.expect Colon
  while u.now.kind == TextToken or u.word == LBracket:
    if u.word == LBracket: u.skipBalanced      # a name for the operand
    discard u.textValue
    u.expect LParen
    let place = u.expression
    u.expect RParen
    if u.failed: return
    let n = u.add(ExprS, NoType, token, u.assign(place, u.numberNode(0'i64, IntT, token), token))
    if last == 0'i32: result = n
    else: u.nodes[int(last)].next = n
    last = n
    if not u.accept(Comma): break
  while not u.atEnd and u.word != RParen:
    if u.word == LParen: u.skipBalanced
    else: u.advance
  u.expect RParen
  discard u.accept(Semicolon)

proc asmStatement(u: CUnit): NodeId =
  ## Only one without instructions, such as a barrier for the compiler, or a pause can be left out.
  let token = u.pos - 1
  while u.accept(VolatileW) or u.accept(InlineW) or u.accept(GotoW): discard
  let start = u.pos
  u.expect LParen
  let code = u.textValue
  if u.failed: return 0'i32
  if code.strip() == "cpuid" and u.word == Colon: return u.noFeatures(token)
  u.pos = start
  u.skipBalanced
  discard u.accept(Semicolon)
  var hasOutput = false      # or an operand that does something
  for i in start + 1 ..< u.pos:
    let t = u.w.tokens[i]
    if t.kind == TextToken and u.text(t.word).startsWith("\"="): hasOutput = true
    let w = knownWord(t)
    if w in {Inc, Dec} or (w == LParen and u.w.tokens[i - 1].kind == NameToken): hasOutput = true
  let isPause = code in ["pause", "rep; nop", "rep;nop", "yield", "nop"]
  let isAlign = code.startsWith(".p2align ") and not code.contains('\n') and not code.contains(';')     # of the code
  let isNothing = isPause or isAlign or (code == "" and not hasOutput)
  result = if isNothing: 0'i32 else: u.add(ExprS, NoType, token, u.oddNode("inline assembly", VoidT, token))

proc statement(u: CUnit): NodeId

proc addStatement(u: CUnit; first: NodeId; list, last: var NodeId) =
  ## `first` may be a list itself.
  if first == 0'i32: return
  if last == 0'i32: list = first
  else: u.nodes[int(last)].next = first
  last = first
  while u.nodes[int(last)].next != 0'i32: last = u.nodes[int(last)].next

proc body(u: CUnit): NodeId =
  ## Of a loop or a branch, a block also without braces.
  let token = u.pos
  let scope = u.openScope
  let mark = u.openNames
  var first, last = 0'i32
  while true:
    let n = u.statement
    u.addStatement n, first, last
    if n == 0'i32 or u.nodeKind(n) != LabelS or u.atEnd or u.word == RBrace: break
  u.closeNames mark
  u.closeScope scope
  result = u.add(BlockS, NoType, token, first, val = int64(scope))

proc forStatement(u: CUnit; token: int): NodeId =
  let scope = u.openScope
  let mark = u.openNames
  u.expect LParen
  var start = 0'i32
  if u.startsDeclaration: start = u.declaration(false)
  elif not u.accept(Semicolon):
    let e = u.expression
    if not u.failed: start = u.add(ExprS, NoType, token, e)
    u.expect Semicolon
  var cond = 0'i32
  if u.word != Semicolon: cond = u.condition(u.expression, token)
  u.expect Semicolon
  var step = 0'i32
  if u.word != RParen: step = u.expression
  u.expect RParen
  inc u.loops
  let inner = u.body
  dec u.loops
  u.closeNames mark
  u.closeScope scope
  result = u.add(ForS, NoType, token, start, cond, step, val = int64(scope))
  u.nodes[int(result)].d = inner

proc switchStatement(u: CUnit; token: int): NodeId =
  u.expect LParen
  let v = u.promoted(u.value(u.expression), token)
  u.expect RParen
  if u.failed: return 0'i32
  let id = u.switchCount
  inc u.switchCount
  u.switches.add id
  u.switchTypes.add u.typeOf(v)
  u.switchScopes.add u.scope
  let inner = u.body
  discard u.switches.pop()
  discard u.switchTypes.pop()
  discard u.switchScopes.pop()
  result = u.add(SwitchS, NoType, token, v, inner, val = int64(id))

proc returnStatement(u: CUnit; token: int): NodeId =
  let typ = u.elemOf(u.names[int(u.function)].typ)
  var v = 0'i32
  if u.word != Semicolon:
    v = u.expression
    if u.failed: return 0'i32
    if u.kindOf(typ) == VoidC: v = u.convert(u.value(v), VoidT, token)
    else: v = u.assignable(v, typ, token)
  u.expect Semicolon
  result = u.add(ReturnS, NoType, token, v)

proc statement(u: CUnit): NodeId =
  u.enter
  defer: u.leave
  let token = u.pos
  result = 0'i32
  if u.now.kind == PackToken:
    while u.now.kind == PackToken: u.packPragma
    return if u.word == RBrace: 0'i32 else: u.statement
  if u.now.kind == NameToken and u.word == NoWord and isWord(u.peek(1), Colon):
    let label = u.labelNamed(u.now.word)
    if u.labels[int(label)].scope >= 0'i32: u.fail "a label that exists already"
    u.labels[int(label)].scope = u.scope
    u.advance
    u.advance
    var a = default(Attributes)
    u.attributes a
    return u.add(LabelS, NoType, token, val = int64(label))
  let w = u.word
  case w
  of LBrace: return u.compound(true)
  of Semicolon:
    u.advance
    return
  of IfW, WhileW, DoW, ForW, SwitchW, ReturnW, BreakW, ContinueW, GotoW, CaseW, DefaultW, AsmW: u.advance
  of LabelW:
    while not u.atEnd and not u.accept(Semicolon): u.advance
    return
  else:
    if u.startsDeclaration:
      if u.word == AttributeW:       # `__attribute__((fallthrough));`
        var a = default(Attributes)
        u.attributes a
        if u.accept(Semicolon): return
        u.pos = token
      return u.declaration(false)
    let e = u.expression
    u.expect Semicolon
    if u.failed: return 0'i32
    return u.add(ExprS, NoType, token, e)
  let mark = u.openNames         # an enum in the condition is not known behind the statement
  case w
  of IfW:
    u.expect LParen
    let cond = u.condition(u.expression, token)
    u.expect RParen
    let yes = u.body
    let no = if u.accept(ElseW): u.body else: 0'i32
    result = u.add(IfS, NoType, token, cond, yes, no)
    u.closeNames mark
  of WhileW:
    u.expect LParen
    let cond = u.condition(u.expression, token)
    u.expect RParen
    inc u.loops
    let inner = u.body
    dec u.loops
    result = u.add(WhileS, NoType, token, cond, inner)
    u.closeNames mark
  of DoW:
    inc u.loops
    let inner = u.body
    dec u.loops
    u.expect WhileW
    u.expect LParen
    let cond = u.condition(u.expression, token)
    u.expect RParen
    u.expect Semicolon
    result = u.add(DoS, NoType, token, cond, inner)
    u.closeNames mark
  of ForW: result = u.forStatement(token)
  of SwitchW:
    result = u.switchStatement(token)
    u.closeNames mark
  of ReturnW: result = u.returnStatement(token)
  of CaseW: result = u.caseLabel(false)
  of DefaultW: result = u.caseLabel(true)
  of AsmW: result = u.asmStatement
  of GotoW:
    if u.accept(Star):
      let target = u.value(u.expression)
      u.expect Semicolon
      u.pointerJumps.add u.scope
      result = u.add(PointerGotoS, NoType, token, target)
    else:
      let label = u.labelNamed(u.now.word)
      u.labels[int(label)].jumps.add u.scope
      u.advance
      u.expect Semicolon
      result = u.add(GotoS, NoType, token, val = int64(label))
  of ContinueW:
    if u.loops == 0: u.fail "continue outside of a loop"
    u.expect Semicolon
    result = u.add(ContinueS, NoType, token)
  else:
    if u.loops == 0 and u.switches.len == 0: u.fail "break outside of a loop"
    u.expect Semicolon
    result = u.add(BreakS, NoType, token)

proc compound(u: CUnit; opensNames: bool): NodeId =
  ## A block with its braces. A label is a statement of its own here, what follows it is the next one.
  let token = u.pos
  let scope = u.openScope
  let mark = u.openNames
  let inner = u.innerNames
  if opensNames: u.innerNames = mark
  u.expect LBrace
  var first, last = 0'i32
  while not u.atEnd and u.word != RBrace: u.addStatement u.statement, first, last
  u.expect RBrace
  u.closeNames mark
  u.innerNames = inner
  u.closeScope scope
  result = u.add(BlockS, NoType, token, first, val = int64(scope))

proc renameParameters(u: CUnit; n: NodeId) =
  ## The length of an array parameter was read with the declaration, the parameters are new variables now.
  if n == 0'i32: return
  let x = u.nodes[int(n)]
  if x.kind == NameN and not u.names[int(x.val)].isGlobal and u.names[int(x.val)].kind == VariableName:
    u.nodes[int(n)].val = int64(u.meaningOf(u.names[int(x.val)].word))
  for child in [x.a, x.b, x.c, x.next]: u.renameParameters child

proc bodyWithLengths(u: CUnit; t: CType): NodeId =
  ## Computes the lengths of parameters like `int a[n][m]` in a block around the body.
  let token = u.pos
  let scope = u.openScope
  var stmts: seq[NodeId] = @[]
  for i in 0 ..< t.params.len:
    var elem = t.params[i]
    while u.kindOf(elem) in {PointerC, ArrayC}:
      if u.isVariableArray(elem): u.renameParameters u.types[int(u.plain(elem))].length
      elem = u.elemOf(elem)
    u.holdLength t.params[i], token, stmts
  stmts.add u.compound(false)
  u.closeScope scope
  result = u.add(BlockS, NoType, token, u.list(stmts), val = int64(scope))

proc hasLength(u: CUnit; typ: TypeId): bool =
  var t = typ
  while u.kindOf(t) in {PointerC, ArrayC}:
    if u.isVariableArray(t): return true
    t = u.elemOf(t)
  result = false

proc functionBody*(u: CUnit; name: NameId; params: var seq[NameId]): NodeId =
  ## The tree of a function, and its parameters as variables.
  u.blocks.shrink 0
  u.labels.shrink 0
  u.cases.shrink 0
  u.switches.shrink 0
  u.switchTypes.shrink 0
  u.switchScopes.shrink 0
  u.pointed.shrink 0
  u.pointerJumps.shrink 0
  u.allocas = 0'i32
  u.switchCount = 0'i32
  u.loops = 0
  u.scope = -1'i32
  u.function = name
  u.pos = int(u.names[int(name)].body)
  let pack = u.pack
  u.pack = int(u.names[int(name)].value)
  let mark = u.openNames
  let inner = u.innerNames
  u.innerNames = mark
  let t = u.types[int(u.names[int(name)].typ)]
  u.showParameterNames u.names[int(name)].typ
  for i in 0 ..< t.params.len:
    let word = t.paramWords[i]
    let n = u.newLocal(word, (if word != 0'i32: u.text(word) else: "unnamed"), u.plain(t.params[i]), u.pos)
    u.names[int(n)].isParam = true
    params.add n
    if word != 0'i32: u.declare word, n
  var hasLengths = false
  for i in 0 ..< t.params.len:
    if u.hasLength(t.params[i]): hasLengths = true
  result = if hasLengths: u.bodyWithLengths(t) else: u.compound(false)
  u.closeNames mark
  u.innerNames = inner
  u.pack = pack
  u.scope = -1'i32
  if u.failed: return
  for i in 0 ..< u.pointed.len:
    for k in 0 ..< u.pointerJumps.len: u.labels[int(u.pointed[i])].jumps.add u.pointerJumps[k]
  for i in 0 ..< u.labels.len:
    if u.labels[i].scope < 0'i32:
      u.fail "a goto to the unknown label " & u.text(u.labels[i].word), int(u.labels[i].token)

proc skipDeclaration(u: CUnit; start: int) =
  ## Goes on behind a declaration with a problem.
  var l = Lost(first: start, last: 0, problem: u.problem, token: u.problemToken)
  u.problem = ""
  u.pos = start
  while not u.atEnd:
    if u.word in {LParen, LBracket, LBrace}:
      let isBody = u.word == LBrace
      u.skipBalanced
      if u.failed: return
      if isBody and (u.isTypeName(u.now) or u.now.kind != NameToken and
                     u.word notin {Semicolon, Comma, Assign, RParen, Star, AttributeW}): break
    elif u.accept(Semicolon): break
    else: u.advance
  l.last = u.pos
  u.lost.add l

proc readUnit*(u: CUnit) =
  ## All declarations of the file. The names in a declaration that cannot be read stay unknown.
  while not u.atEnd:
    if u.now.kind == PackToken:
      u.packPragma
      continue
    if u.accept(Semicolon): continue
    let start = u.pos
    let mark = u.openNames
    if u.word == AsmW:
      u.advance
      u.skipBalanced
      continue
    u.scope = -1'i32
    discard u.declaration(true)
    if u.failed:
      u.closeNames mark
      u.skipDeclaration start
    if u.failed: return
