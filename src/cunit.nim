## A C file of the program while it is translated to Leng: its types, names and the tree of the function that is being
## translated. `cparse.nim` fills it, `cnodes.nim` has the rules of C for expressions, `ctoleng.nim` writes the Leng
## nodes.
##
## The bodies of functions are only skipped when a file is read. Headers have many functions, and a body is translated
## when the function is called first.

import std / [tables, strutils]
import "../compiler/src/lib" / nifcore
import ctokens

type
  TypeId* = int32       ## index in `CUnit.types`
  NodeId* = int32       ## index in `CUnit.nodes`, 0 for none
  NameId* = int32       ## index in `CUnit.names`, -1 for none

  CKind* = enum
    VoidC, BoolC, IntC, FloatC, PointerC, ArrayC, FunctionC, RecordC, VectorC,
    OddC          ## `long double` and others that only have a size here

  Qualifier* = enum
    ConstQ, VolatileQ, AtomicQ

  CField* = object
    word*: int32          ## the name, 0 for none
    typ*: TypeId
    bit*: int             ## where it begins, in bits
    width*: int           ## of a bit field, else 0
    sym*: SymId

  CType* = object
    kind*: CKind
    signed*, plainChar*: bool
    rank*: int8           ## of an integer type
    isUnion*, isComplete*: bool
    isWide*: bool         ## an integer of 128 bits, a record with the lower and the upper half
    isTransparent*: bool  ## a union that is a parameter with the type of its first field
    isVariadic*, hasPrototype*: bool
    quals*: set[Qualifier]
    plain*: TypeId        ## the same type without qualifiers and without the alignment of a typedef
    variant: TypeId       ## the next type with the same `plain`
    size*, align*: int
    asked*: int           ## the alignment that a typedef gives the type, or 0
    elem*: TypeId         ## of a pointer, array or vector, or the result of a function
    count*: int           ## of an array, -1 if it is not known
    length*: NodeId       ## the expression for the length of an array that is no constant
    word*: int32          ## the tag of a struct or enum, or the name of an `OddC`
    params*: seq[TypeId]
    paramWords*: seq[int32]
    fields*: seq[CField]
    sym*: SymId
    isDeclared*: bool     ## the program has the Leng type

  NameKind* = enum
    TypeName, VariableName, FunctionName, NumberName    ## NumberName: a constant of an enum

  CName* = object
    ## What a name of the C file stands for.
    kind*: NameKind
    word*: int32
    typ*: TypeId
    sym*: SymId
    cname*: string        ## for the linker
    value*: int64
    isGlobal*, isStatic*, isDefined*, isInline*, isThread*: bool
    isDeclared*: bool     ## the program has the Leng declaration
    isParam*: bool
    isKept*: bool         ## a hidden variable that gets its value once
    initial*: NodeId
    body*: int32          ## the token `{` of a function, or -1
    token*: int32         ## where it is declared
    scope*: int32         ## the block of a local variable
    first*, last*: int32  ## the priority as a constructor and as a destructor, or 0

  NodeKind* = enum
    NoNode,
    # expressions
    NumberN,        ## val
    RealN,          ## val: the bits of a float64
    TextN,          ## val: index in `texts`, an array of char
    WideTextN,      ## the same with elements of 2 or 4 bytes
    NameN,          ## val: a variable or function
    BinaryN,        ## word, a, b
    AndN, OrN,      ## a, b
    NotN, NegN, ComplementN,
    CastN,          ## a
    DecayN,         ## a: an array, the value is the address of its first element
    AddressN,       ## a, val: 1 for the copy of a struct that is a variable argument
    DerefN,         ## a
    IndexN,         ## a: an array in place, b
    MemberN,        ## a, val: the field `val` of its record type
    AssignN,        ## a = b
    UpdateN,        ## a word= b, val: the type of the operation
    StepN,          ## a++ and so on. word: Plus or Minus, val: 1 if the old value is the result
    CondN,          ## a ? b : c
    CommaN,         ## a, b
    CallN,          ## a: the function, b: the first argument
    BlockN,         ## ({ ... }) a: the block, b: its last expression
    CompoundN,      ## (T){...} val: its hidden variable, a
    RecordN,        ## {...} a: the first `SlotN`
    SlotN,          ## val: index of the element or field, a
    ZeroN,          ## the zero of an aggregate
    VaStartN, VaArgN,            ## a: the address of the list
    AtomicN,        ## val: index in `ctoleng.Atomics`, b: the first argument
    CompareSwapN,   ## b: the first of place, address of the expected value, new value, weak, two orders. A `_Bool`
    OverflowN,      ## word: Plus, Minus or Star, a, b, c: the address for the result
    VectorN,        ## word: index of the operation, b: the first argument
    SizeN,          ## the size of the variable array a
    OddN,           ## val: index in `texts`, something that lengi does not support
    UnreachableN,   ## `__builtin_unreachable()`
    # initial values as they are written
    ListN,          ## {...} a: the first `ItemN`
    ItemN,          ## a: the value, b: the first designator
    FieldD, IndexD, ## designators, val, for IndexD the last one in c
    # statements
    BlockS,         ## a: the first statement, val: the block
    ExprS, IfS, WhileS, DoS,
    ForS,           ## a: start, b: condition, c: step, d: body, val: the block
    SwitchS,        ## a, b, val: the switch
    LabelS,         ## val: index in `labels`
    GotoS, PointerGotoS,         ## val, a: the address of the label
    BreakS, ContinueS, ReturnS,
    VarS            ## val: the variable, a: its initial value

  Node* = object
    kind*: NodeKind
    emits*: bool          ## Leng needs statements for it
    calls*: bool          ## it calls something
    depth*: int32         ## of the tree below
    word*: int32          ## an operator, a `Word`
    typ*: TypeId
    a*, b*, c*, d*, next*: NodeId
    token*: int32
    val*: int64

  Block* = object
    parent*: int32
    vars*: seq[NameId]
    hoisted*: seq[NameId]     ## variables that are declared at the start of the block

  Label* = object
    word*: int32              ## 0 for a `case`
    scope*: int32             ## its block, -1 before it is seen
    jumps*: seq[int32]        ## the blocks of the jumps to it
    token*: int32
    sym*: SymId

  Case* = object
    lo*, hi*: int64
    isDefault*: bool
    label*: int32
    owner*: int32             ## index of the switch

  Lost* = object
    ## A declaration that cannot be read.
    first*, last*: int        ## its tokens
    problem*: string
    token*: int

  Undo = object
    word, old: int32
    isTag: bool

  Shown = object
    ## An enum constant or a tag that is declared between the parentheses of a function.
    typ: TypeId               ## of the function
    word, meaning: int32
    isTag: bool

  CUnitObj* = object
    number*: int              ## it is part of the names in Leng
    path*: string
    w*: Words
    pos*: int                 ## of the parser in `w.tokens`
    pool*: Pool
    types*: seq[CType]
    names*: seq[CName]
    nodes*: seq[Node]
    texts*: seq[string]       ## the elements of texts, or messages
    pointers: Table[int32, TypeId]
    meaning: seq[int32]       ## by word: the name that it stands for now, or 0
    tags: seq[int32]          ## by word: the type of `struct x`
    undo: seq[Undo]
    shown: seq[Shown]
    innerNames*: int          ## where the names of the innermost block begin in `undo`
    byLinkName*: Table[string, NameId]     ## functions and variables that other files can see
    blocks*: seq[Block]
    labels*: seq[Label]
    cases*: seq[Case]
    scope*: int32             ## the open block of the function, -1 outside
    switches*: seq[int32]     ## the open ones
    switchTypes*: seq[TypeId]
    switchScopes*: seq[int32]    ## the blocks around them
    switchCount*: int32
    loops*: int
    function*: NameId         ## that is being translated, or -1
    counter: int              ## of the names in Leng
    pack*: int                ## `#pragma pack`, 0 for none
    packs*: seq[int]          ## of `push`
    packNames*: seq[string]   ## of `push, name`
    problem*: string          ## why the function or declaration cannot be translated, or ""
    problemToken*: int
    globals*: seq[NameId]     ## what the file declares outside of functions
    isShared*: bool           ## its static functions can be called from outside, it is an `emit` or a header
    procNames*: seq[string]   ## for an `emit` in a proc: its variables, as the C code of the compiler names them
    lost*: seq[Lost]
    constructors*, destructors*: seq[NameId]        ## the functions with these attributes, in the order of the file
    pointed*: seq[int32]      ## the labels whose address the function takes
    pointerJumps*: seq[int32]     ## the blocks of the jumps to such a label
    allocas*: NameId          ## the list of the blocks from `alloca` in this function, or 0
    root*: string             ## the folder that the C compiler was called in
    fileIds*: seq[FileId]     ## of `w.files`, filled in when they are needed
    intrinsics*: Table[string, SymId]
    looseTypes*: Table[TypeId, TypeId]      ## a packed struct with one member of the type
    firstNode*, firstText*: int   ## behind what belongs to no function
    nesting: int              ## how many constructs around the current one are being read
  CUnit* = ref CUnitObj

const
  # the numbers of the basic types
  NoType* = 0'i32
  VoidT* = 1'i32
  BoolT* = 2'i32
  CharT* = 3'i32
  ScharT* = 4'i32
  UcharT* = 5'i32
  ShortT* = 6'i32
  UshortT* = 7'i32
  IntT* = 8'i32
  UintT* = 9'i32
  LongT* = 10'i32
  UlongT* = 11'i32
  LongLongT* = 12'i32
  UlongLongT* = 13'i32
  FloatT* = 14'i32
  DoubleT* = 15'i32
  LongDoubleT* = 16'i32
  Int128T* = 17'i32
  VaListT* = 18'i32          ## an array of one record, as on x86-64
  VaRecordT* = 19'i32
  VoidPtrT* = 20'i32
  CharPtrT* = 21'i32
  Uint128T* = 22'i32

proc fail*(u: CUnit; what: string; token = -1) =
  ## The first problem counts. The parser goes to the end, where every loop stops.
  if u.problem.len == 0:
    u.problem = what
    u.problemToken = if token >= 0: token else: min(u.pos, u.w.tokens.len - 1)
  u.pos = u.w.tokens.len - 1

proc failed*(u: CUnit): bool {.inline.} = u.problem.len > 0

const MaxDepth = 2000      # every level takes a part of the stack, here and in all later steps

proc tooDeep(u: CUnit) = u.fail "code that is nested this deep"

proc enter*(u: CUnit) {.inline.} =
  inc u.nesting
  if u.nesting > MaxDepth: tooDeep u

proc leave*(u: CUnit) {.inline.} = dec u.nesting

proc text*(u: CUnit; word: int32): string = u.w.names[int(word)]

proc whyUnknown*(u: CUnit; word: int32): string =
  ## The problem with the declaration of this name, "" for a name that the file does not declare.
  result = ""
  if u.text(word) in u.procNames:
    return ", which is a variable of the proc in the C code of the compiler. Put the variable itself into the " &
           "emit: {.emit: [x, \" = 1;\"].}"
  for k in 0 ..< u.lost.len:
    let l = u.lost[k]
    var depth = 0
    for i in l.first ..< l.last:
      let w = u.w.tokens[i].word
      if w == int32(ord(LBrace)): inc depth
      elif w == int32(ord(RBrace)): dec depth
      elif w == word and depth == 0:
        return " (its declaration in line " & $u.w.tokens[l.token].line & " has " & l.problem & ")"

# Types

proc newType*(u: CUnit; t: CType): TypeId =
  result = int32(u.types.len)
  u.types.add t
  let plain = u.types[int(result)].plain
  if plain == NoType:
    u.types[int(result)].plain = result
    u.types[int(result)].variant = NoType
  else:
    u.types[int(result)].variant = u.types[int(plain)].variant
    u.types[int(plain)].variant = result

proc blankType*(kind: CKind; size, align: int): CType =
  CType(kind: kind, signed: false, plainChar: false, rank: 0'i8, isUnion: false, isComplete: true, isWide: false,
        isTransparent: false, isVariadic: false, hasPrototype: true, quals: {}, plain: NoType,
        variant: NoType, size: size, align: align, asked: 0, elem: NoType, count: -1, length: 0'i32, word: 0'i32,
        params: @[], paramWords: @[], fields: @[], sym: SymId(0), isDeclared: false)

proc plain*(u: CUnit; t: TypeId): TypeId {.inline.} = u.types[int(t)].plain
proc kindOf*(u: CUnit; t: TypeId): CKind {.inline.} = u.types[int(u.plain(t))].kind
proc elemOf*(u: CUnit; t: TypeId): TypeId {.inline.} = u.types[int(u.plain(t))].elem
proc sizeOf*(u: CUnit; t: TypeId): int {.inline.} = u.types[int(u.plain(t))].size
proc alignOf*(u: CUnit; t: TypeId): int {.inline.} =
  if u.types[int(t)].asked > 0: u.types[int(t)].asked else: u.types[int(u.plain(t))].align
proc hasLowerAlign*(u: CUnit; t: TypeId): bool {.inline.} =
  ## A typedef asks for less than the type needs, like `__m128i_u`.
  u.types[int(t)].asked > 0 and u.types[int(t)].asked < u.types[int(u.plain(t))].align
proc countOf*(u: CUnit; t: TypeId): int {.inline.} = u.types[int(u.plain(t))].count
proc isSigned*(u: CUnit; t: TypeId): bool {.inline.} = u.types[int(u.plain(t))].signed
proc isCompleteType*(u: CUnit; t: TypeId): bool {.inline.} = u.types[int(u.plain(t))].isComplete
proc fieldAt*(u: CUnit; t: TypeId; i: int): CField = u.types[int(u.plain(t))].fields[i]
proc fieldCount*(u: CUnit; t: TypeId): int = u.types[int(u.plain(t))].fields.len
proc hasQualifier*(u: CUnit; t: TypeId; q: Qualifier): bool {.inline.} = u.types[int(t)].quals.contains(q)

proc isWide*(u: CUnit; t: TypeId): bool {.inline.} = u.types[int(u.plain(t))].isWide
proc isInteger*(u: CUnit; t: TypeId): bool = u.kindOf(t) in {IntC, BoolC}
proc isArithmetic*(u: CUnit; t: TypeId): bool = u.kindOf(t) in {IntC, BoolC, FloatC}
proc isScalarType*(u: CUnit; t: TypeId): bool = u.kindOf(t) in {IntC, BoolC, FloatC, PointerC}
proc isAggregate*(u: CUnit; t: TypeId): bool = u.kindOf(t) in {RecordC, ArrayC, VectorC}
proc isUnionType*(u: CUnit; t: TypeId): bool = u.kindOf(t) == RecordC and u.types[int(u.plain(t))].isUnion
proc isVariableArray*(u: CUnit; t: TypeId): bool {.inline.} =
  ## An element of it may be one, too.
  u.types[int(u.plain(t))].length != 0'i32

proc pointerTo*(u: CUnit; t: TypeId): TypeId =
  result = u.pointers.getOrDefault(t, NoType)
  if result == NoType:
    var p = blankType(PointerC, 8, 8)
    p.elem = t
    result = newType(u, p)
    u.pointers[t] = result

proc arrayOf*(u: CUnit; elem: TypeId; count: int): TypeId =
  ## `count` is -1 for an array of unknown length.
  const Largest = 1 shl 40
  if count > 0 and u.sizeOf(elem) > Largest div count:
    u.fail "an array of this size"
    return elem
  var a = blankType(ArrayC, max(count, 0) * u.sizeOf(elem), u.alignOf(elem))
  a.elem = elem
  a.count = count
  a.isComplete = count >= 0
  result = newType(u, a)

proc newSym*(u: CUnit; name: string; isLocal = false): SymId

proc vectorType*(u: CUnit; elem: TypeId; size: int): TypeId =
  ## For the program it is a struct with an array.
  var t = blankType(VectorC, size, size)
  t.elem = elem
  t.count = size div u.sizeOf(elem)
  t.sym = newSym(u, "vector")
  t.fields.add CField(word: 0'i32, typ: u.arrayOf(elem, t.count), bit: 0, width: 0, sym: newSym(u, "elements"))
  result = newType(u, t)

proc qualified*(u: CUnit; t: TypeId; quals: set[Qualifier]): TypeId =
  ## An array gets the qualifiers of its elements.
  if quals <= u.types[int(t)].quals: return t
  if u.types[int(t)].kind != ArrayC:
    let wanted = u.types[int(t)].quals + quals
    result = u.types[int(u.types[int(t)].plain)].variant
    while result != NoType:
      let v = addr u.types[int(result)]
      if v.quals == wanted and v.asked == u.types[int(t)].asked: return
      result = v.variant
  var q = u.types[int(t)]
  if q.kind == ArrayC:
    q.elem = qualified(u, q.elem, quals)
    q.plain = NoType
    return newType(u, q)
  q.quals = q.quals + quals
  result = newType(u, q)

proc newSym*(u: CUnit; name: string; isLocal = false): SymId =
  inc u.counter
  result = u.pool.symId(name, u.counter, if isLocal: "" else: "c" & $u.number)

# Names

proc growTo(s: var seq[int32]; n: int) =
  while s.len <= n: s.add 0'i32

proc meaningOf*(u: CUnit; word: int32): NameId =
  ## 0 if the word is not declared, the first name is not used.
  if int(word) < u.meaning.len: u.meaning[int(word)] else: 0'i32

proc tagOf*(u: CUnit; word: int32): TypeId =
  if int(word) < u.tags.len: u.tags[int(word)] else: NoType

proc declare*(u: CUnit; word: int32; name: NameId) =
  growTo u.meaning, int(word)
  u.undo.add Undo(word: word, old: u.meaning[int(word)], isTag: false)
  u.meaning[int(word)] = name

proc declareTag*(u: CUnit; word: int32; t: TypeId) =
  growTo u.tags, int(word)
  u.undo.add Undo(word: word, old: u.tags[int(word)], isTag: true)
  u.tags[int(word)] = t

proc openNames*(u: CUnit): int = u.undo.len

proc closeNames*(u: CUnit; mark: int) =
  ## The names that were declared since `openNames` have their old meaning again.
  while u.undo.len > mark:
    let last = u.undo.pop()
    if last.isTag: u.tags[int(last.word)] = last.old
    else: u.meaning[int(last.word)] = last.old

proc keepParameterNames*(u: CUnit; mark: int; typ: TypeId) =
  ## The tags and enum constants since `mark` count also in the body of the function, see `showParameterNames`.
  for i in mark ..< u.undo.len:
    let word = u.undo[i].word
    if u.undo[i].isTag: u.shown.add Shown(typ: typ, word: word, meaning: u.tagOf(word), isTag: true)
    elif u.names[int(u.meaningOf(word))].kind == NumberName:
      u.shown.add Shown(typ: typ, word: word, meaning: u.meaningOf(word), isTag: false)

proc showParameterNames*(u: CUnit; typ: TypeId) =
  for i in 0 ..< u.shown.len:
    if u.shown[i].typ == typ:
      if u.shown[i].isTag: u.declareTag u.shown[i].word, u.shown[i].meaning
      else: u.declare u.shown[i].word, u.shown[i].meaning

proc isTagHere*(u: CUnit; word: int32; mark: int): bool =
  ## The tag was declared since `mark`.
  for i in mark ..< u.undo.len:
    if u.undo[i].isTag and u.undo[i].word == word: return true
  result = false

proc blankName*(kind: NameKind; word: int32; typ: TypeId; token: int): CName =
  CName(kind: kind, word: word, typ: typ, sym: SymId(0), cname: "", value: 0'i64, isGlobal: false, isStatic: false,
        isDefined: false, isInline: false, isThread: false, isDeclared: false, isParam: false, isKept: false,
        initial: 0'i32, body: -1'i32, token: int32(token), scope: -1'i32, first: 0'i32, last: 0'i32)

proc newName*(u: CUnit; n: CName): NameId =
  result = int32(u.names.len)
  u.names.add n

proc newLocal*(u: CUnit; word: int32; name: string; typ: TypeId; token: int): NameId =
  ## A variable of the function, or a hidden one if `word` is 0.
  var n = blankName(VariableName, word, typ, token)
  n.sym = newSym(u, name, isLocal = true)
  n.isDefined = true
  n.scope = u.scope
  result = newName(u, n)

proc mergeTypes(u: CUnit; name: NameId; typ: TypeId) =
  ## Of a second declaration: it may add the length of an array or the parameters of a function.
  let old = u.names[int(name)].typ
  if u.kindOf(old) == ArrayC and u.countOf(old) < 0: u.names[int(name)].typ = typ
  elif u.kindOf(old) == FunctionC and u.kindOf(typ) == FunctionC and not u.types[int(u.plain(old))].hasPrototype and
      u.names[int(name)].body < 0'i32: u.names[int(name)].typ = typ

proc globalNamed(u: CUnit; kind: NameKind; word: int32; typ: TypeId; token: int; isStatic: bool;
                 linkName: string): NameId =
  let cname = if linkName.len > 0: linkName else: u.text(word)
  result = u.meaningOf(word)
  if result == 0'i32 or u.names[int(result)].kind != kind or
      u.names[int(result)].cname.len == 0:       # a local variable, also a static one
    result = u.byLinkName.getOrDefault(cname, 0'i32)
  if result != 0'i32:
    u.mergeTypes result, typ
    if u.meaningOf(word) != result: u.declare word, result
    if linkName.len > 0 and linkName != u.names[int(result)].cname:
      # the last declaration names the function for the linker, glibc has such ones for C23
      u.names[int(result)].cname = linkName
      if not u.byLinkName.hasKey(linkName): u.byLinkName[linkName] = result
    return
  var n = blankName(kind, word, typ, token)
  n.isGlobal = true
  n.isStatic = isStatic
  n.cname = cname
  n.sym = newSym(u, u.text(word))
  result = u.newName(n)
  u.declare word, result
  u.globals.add result
  if not isStatic: u.byLinkName[cname] = result

proc functionNamed*(u: CUnit; word: int32; typ: TypeId; token: int; isStatic = false; linkName = ""): NameId =
  ## The function of the file with this name, a new one if there is none yet.
  u.globalNamed(FunctionName, word, typ, token, isStatic, linkName)

proc variableNamed*(u: CUnit; word: int32; typ: TypeId; token: int; isStatic = false; linkName = ""): NameId =
  u.globalNamed(VariableName, word, typ, token, isStatic, linkName)

proc hiddenGlobal*(u: CUnit; typ: TypeId; token: int): NameId =
  ## A variable that lives as long as the program and has no name for others.
  var n = blankName(VariableName, 0'i32, typ, token)
  n.isGlobal = true
  n.isStatic = true
  n.isDefined = true
  n.sym = newSym(u, "literal")
  result = u.newName(n)

# Nodes

proc newNode*(u: CUnit; n: Node): NodeId =
  result = int32(u.nodes.len)
  u.nodes.add n

proc blankNode*(kind: NodeKind; typ: TypeId; token: int): Node =
  Node(kind: kind, emits: false, calls: false, depth: 0'i32, word: 0'i32, typ: typ, a: 0'i32, b: 0'i32, c: 0'i32,
       d: 0'i32, next: 0'i32, token: int32(token), val: 0'i64)

proc takeFrom(parent: var Node; u: CUnit; first: NodeId) =
  ## What a list of children means for the node above.
  var n = first
  while n != 0'i32:
    let x = addr u.nodes[int(n)]
    if x.emits: parent.emits = true
    if x.calls: parent.calls = true
    if x.depth >= parent.depth: parent.depth = x.depth + 1'i32
    n = x.next

proc checkDepth*(u: CUnit; n: NodeId) {.inline.} =
  if u.nodes[int(n)].depth > int32(MaxDepth): tooDeep u

proc isSwapped*(word: int32): bool {.inline.} =
  ## Leng has no `>`, the operands change their places.
  word == int32(ord(Greater)) or word == int32(ord(GreaterEq))

proc add*(u: CUnit; kind: NodeKind; typ: TypeId; token: int; a = 0'i32; b = 0'i32; c = 0'i32; word = 0'i32;
          val = 0'i64): NodeId =
  ## A node with children. It needs statements if one of them does. `b` may be the first of a list.
  var n = blankNode(kind, typ, token)
  n.a = a
  n.b = b
  n.c = c
  n.word = word
  n.val = val
  n.takeFrom u, a
  let aCalls = n.calls
  n.takeFrom u, b
  n.takeFrom u, c
  if kind in {AssignN, UpdateN, StepN, CondN, CommaN, BlockN, CompoundN, VaStartN, VaArgN, OverflowN, VectorN,
              UnreachableN} or
      (kind == AtomicN and word != 0'i32) or
      (kind == BinaryN and isSwapped(word) and aCalls and u.nodes[int(b)].calls):
    n.emits = true
  if kind in {CallN, AtomicN, CompareSwapN, OddN}: n.calls = true
  result = newNode(u, n)

proc typeOf*(u: CUnit; n: NodeId): TypeId {.inline.} = u.nodes[int(n)].typ
proc nodeKind*(u: CUnit; n: NodeId): NodeKind {.inline.} = u.nodes[int(n)].kind
proc isNumber*(u: CUnit; n: NodeId): bool {.inline.} = u.nodes[int(n)].kind == NumberN

proc newText*(u: CUnit; s: string): int64 =
  u.texts.add s
  result = int64(u.texts.len - 1)

proc numberNode*(u: CUnit; val: int64; typ: TypeId; token: int): NodeId =
  u.add(NumberN, typ, token, val = val)

proc nameNode*(u: CUnit; n: NameId; token: int): NodeId =
  u.add(NameN, u.names[int(n)].typ, token, val = int64(n))

proc oddNode*(u: CUnit; what: string; typ: TypeId; token: int): NodeId =
  ## Reported as unsupported when the program gets there.
  u.add(OddN, typ, token, val = newText(u, what))

proc integerType(u: CUnit; size: int; signed: bool; rank: int8) =
  var t = blankType(IntC, size, size)
  t.signed = signed
  t.rank = rank
  discard newType(u, t)

proc wideType(u: CUnit; name: string; signed: bool): TypeId =
  var t = blankType(RecordC, 16, 16)
  t.isWide = true
  t.signed = signed
  for i in 0 .. 1: t.fields.add CField(word: 0'i32, typ: UlongT, bit: i * 64, width: 0, sym: newSym(u, "half"))
  t.sym = newSym(u, name)
  result = newType(u, t)

proc oddType*(u: CUnit; name: string; size, align: int): TypeId =
  var t = blankType(OddC, size, align)
  t.word = wordId(u.w, name)
  result = newType(u, t)

proc alignedType*(u: CUnit; t: TypeId; align: int): TypeId =
  ## The same type, but it asks for another alignment.
  if align <= 0 or align == u.alignOf(t): return t
  var a = u.types[int(t)]
  a.asked = align
  result = newType(u, a)

proc declareType*(u: CUnit; name: string; t: TypeId) =
  var n = blankName(TypeName, wordId(u.w, name), t, 0)
  n.isGlobal = true
  declare u, n.word, newName(u, n)

proc newUnit*(path: string; number: int; pool: Pool): CUnit =
  let u = CUnit(number: number, path: path, w: initWords(), pos: 0, pool: pool, types: @[], names: @[], nodes: @[],
                texts: @[], pointers: initTable[int32, TypeId](), meaning: @[], tags: @[], undo: @[], shown: @[],
                innerNames: 0, byLinkName: initTable[string, NameId](), blocks: @[], labels: @[], cases: @[], scope: -1'i32,
                switches: @[], switchTypes: @[], switchScopes: @[], switchCount: 0'i32, loops: 0,
                function: -1'i32, counter: 0, pack: 0, packs: @[], packNames: @[], problem: "", problemToken: 0,
                globals: @[], isShared: false, procNames: @[], lost: @[],
                constructors: @[], destructors: @[], pointed: @[], pointerJumps: @[], allocas: 0'i32, root: "",
                fileIds: @[], intrinsics: initTable[string, SymId](),
                looseTypes: initTable[TypeId, TypeId](), firstNode: 0, firstText: 0, nesting: 0)
  discard newType(u, blankType(OddC, 0, 1))
  discard newType(u, blankType(VoidC, 1, 1))     # GCC gives `void` the size 1
  discard newType(u, blankType(BoolC, 1, 1))
  const Sizes = [1, 1, 1, 2, 2, 4, 4, 8, 8, 8, 8]
  const Ranks = [1'i8, 1'i8, 1'i8, 2'i8, 2'i8, 3'i8, 3'i8, 4'i8, 4'i8, 5'i8, 5'i8]
  for i in 0 ..< Sizes.len: integerType u, Sizes[i], (i == 0 or i mod 2 == 1), Ranks[i]
  u.types[int(CharT)].plainChar = true
  discard newType(u, blankType(FloatC, 4, 4))
  discard newType(u, blankType(FloatC, 8, 8))
  discard oddType(u, "long double", 16, 16)
  discard wideType(u, "int128", true)
  var list = blankType(ArrayC, 24, 8)
  list.elem = VaRecordT
  list.count = 1
  discard newType(u, list)
  var fields: seq[CField] = @[]
  for i in 0 .. 2:
    fields.add CField(word: 0'i32, typ: VoidPtrT, bit: i * 64, width: 0, sym: newSym(u, "va"))
  var rec = blankType(RecordC, 24, 8)
  rec.fields = fields
  rec.sym = newSym(u, "va_list")
  discard newType(u, rec)
  discard pointerTo(u, VoidT)
  discard pointerTo(u, CharT)
  discard wideType(u, "uint128", false)
  # number 0 means that there is none
  discard newName(u, blankName(TypeName, 0'i32, NoType, 0))
  discard newNode(u, blankNode(NoNode, NoType, 0))
  u.texts.add ""
  declareType u, "__builtin_va_list", VaListT
  declareType u, "__int128", Int128T
  declareType u, "__uint128_t", Uint128T
  for (name, size) in items([("_Float128", 16), ("__float128", 16), ("_Float64x", 16)]):
    declareType u, name, oddType(u, name, size, size)
  declareType u, "_Float32", FloatT
  declareType u, "_Float64", DoubleT
  declareType u, "_Float32x", DoubleT
  result = u
