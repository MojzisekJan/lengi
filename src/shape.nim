## Whether a tree that was read from a Leng file has the form the grammar gives it.
##
## The rest of lengi takes a node apart by position and does not look whether a part is there or what kind it is. So
## every declaration passes here once, right after it is parsed: the number of parts of every node, the kind of each
## part, names that are declared twice in one scope, `break` and `continue` in a place that has no loop. Trees that
## lengi makes itself from C code do not come here.
##
## The form of a node is a string with one letter for each part, see `one`. A `.` in front of a letter allows an empty
## part, `?` behind it makes the part optional, `*` and `+` repeat it.
##
## The grammar is in `doc/internals/leng-spec.md` of the compiler. Where the compiler writes more than the grammar has,
## as in `(div T X X .)` or `(kv Y X 1)`, the form follows the compiler.

import std / tables
import "../compiler/src/lib" / [nifcoreparse, nifcdecl]
import textcheck

type
  Shadowed = object
    sym: SymId
    scope: int32

  Mark = object
    undo: int
    scope: int32

  Checker* = object
    tags: TagPool
    pool: Pool
    what: string                  ## the first problem, "" when there is none
    at: Cursor                    ## the node with the problem
    breakable: int                ## open `while`, `loop` and `case`
    inProc: bool
    scope, lastScope: int32       ## a scope has a number that no other scope of the module has
    names: Table[SymId, int32]    ## the scope a local name was declared in last
    undo: seq[Shadowed]           ## what the open scopes have hidden
    marks: seq[Mark]
    labels: Table[SymId, bool]

const
  MaxAlign = 1 shl 28             ## the largest alignment GCC takes
  MaxBits = 64

proc newChecker*(pool: Pool; tags: TagPool): Checker =
  Checker(tags: tags, pool: pool, what: "", at: default(Cursor), names: initTable[SymId, int32](), undo: @[],
          marks: @[], labels: initTable[SymId, bool]())

proc fail(c: var Checker; n: Cursor; what: string) =
  if c.what.len == 0:
    c.what = what
    c.at = n

template failed(c: Checker): bool = c.what.len > 0

proc tagOf(c: Checker; n: Cursor): string = tagName(c.tags, resolvedTagId(n))

proc brief(c: Checker; n: Cursor): string =
  ## A part for a message.
  if n.kind != TagLit: return "`" & shown(toString(n, includeLineInfo = false), 40) & "`"
  result = "`(" & shown(tagOf(c, n), 30)
  if n.cursorJump > 0'u64: result.add " ..."
  result.add ")`"

proc partName(code: char): string =
  case code
  of 'D': ":NAME"
  of 'Y': "NAME"
  of 'I', 'U': "NUMBER"
  of 'R': "\"TEXT\""
  of 'W': "\"SUFFIX\""
  of 'A': "LITERAL"
  of 'X', 'G': "EXPR"
  of 'C': "CONDITION"
  of 'L': "PLACE"
  of 'T': "TYPE"
  of 'S': "STMT"
  of 'P': "PRAGMAS"
  of 'M': "(params ...)"
  of 'Q': "(QUALIFIER)"
  of 'F': "(efld :NAME NUMBER)"
  of 'p': "(param :NAME PRAGMAS TYPE)"
  of 'N': "(ranges ...)"
  of 'V': "VALUE"
  of 'B': "(lab)"
  of 'O': "STMTS"
  of 'E': "."
  else: "ANY"

proc formOf(tag, shape: string): string =
  ## The form for a message: `(var :NAME PRAGMAS TYPE|. EXPR|.)`.
  result = "`(" & tag
  var i = 0
  while i < shape.len:
    let dot = shape[i] == '.'
    if dot: inc i
    result.add " " & partName(shape[i])
    if dot or shape[i] in {'P', 'M', 'O'}: result.add "|."
    inc i
    if i < shape.len and shape[i] in {'?', '*', '+'}:
      result.add shape[i]
      inc i
  result.add ")`"

proc openScope(c: var Checker) =
  c.marks.add Mark(undo: c.undo.len, scope: c.scope)
  inc c.lastScope
  c.scope = c.lastScope

proc closeScope(c: var Checker) =
  let m = c.marks.pop()
  while c.undo.len > m.undo:
    let u = c.undo.pop()
    c.names[u.sym] = u.scope
  c.scope = m.scope

proc declare(c: var Checker; name: Cursor) =
  ## `name` is a SymbolDef.
  let s = symId(name, c.pool)
  let old = c.names.getOrDefault(s, 0'i32)
  if old == c.scope: fail c, name, "the name " & brief(c, name) & " is declared twice in one scope"
  else:
    if old != 0'i32: c.undo.add Shadowed(sym: s, scope: old)
    c.names[s] = c.scope

proc expr(c: var Checker; n: Cursor)
proc typ(c: var Checker; n: Cursor)
proc stmt(c: var Checker; n: Cursor)
proc pragmas(c: var Checker; n: Cursor)
proc children(c: var Checker; n: Cursor; shape: string)

proc isInt(n: Cursor): bool {.inline.} = n.kind == IntLit or n.kind == UIntLit

proc fits(n: Cursor; code: char): bool =
  ## By the kind of the part alone, to tell whether an optional part is there.
  case code
  of 'D': n.kind == SymbolDef
  of 'Y': n.kind == Symbol
  of 'I', 'U': isInt(n)
  of 'R': n.kind == StrLit
  of 'W': n.kind == StrLit or n.kind == Ident
  of 'A': n.kind in {IntLit, UIntLit, FloatLit, CharLit, StrLit}
  of 'X', 'L', 'V', 'C': n.kind in {Symbol, IntLit, UIntLit, FloatLit, CharLit, StrLit, TagLit}
  of 'G': n.kind in {Symbol, IntLit, UIntLit, FloatLit, CharLit, StrLit, TagLit, Ident}
  of 'T': n.kind == Symbol or n.kind == TagLit
  else: n.kind == TagLit

proc expected(c: var Checker; n: Cursor; what: string) =
  fail c, n, what & " is expected here, not " & brief(c, n)

proc place(c: var Checker; n: Cursor) =
  if n.kind == Symbol or n.exprKind in {DerefC, AtC, DotC, PatC, BaseobjC, ErrvC, OvfC, ParC}: expr c, n
  else: expected c, n, "a place that can be assigned: a name or a deref, at, dot, pat, baseobj, errv or ovf node"

proc number(c: var Checker; n: Cursor; lowest, highest: int64; what: string): int64 =
  result = lowest
  if not isInt(n): expected c, n, "a number"
  elif n.kind == UIntLit and uintVal(n) > uint64(highest): fail c, n, what
  else:
    result = if n.kind == IntLit: intVal(n) else: int64(uintVal(n))
    if result < lowest or result > highest: fail c, n, what

proc pragma(c: var Checker; n: Cursor) =
  if n.kind != TagLit:
    expected(c, n, "a pragma like `(inline)`")
    return
  case n.pragmaKind
  of AlignP:
    children c, n, "I"
    if not failed(c):
      let x = number(c, sub(n), 1'i64, int64(MaxAlign), "an alignment is a power of two up to " & $MaxAlign)
      if not failed(c) and (x and (x - 1'i64)) != 0'i64: fail c, sub(n), "an alignment is a power of two, not " & $x
  of BitsP:
    children c, n, "I"
    if not failed(c):
      # 0 is no bit field, as for the C that the compiler writes
      discard number(c, sub(n), 0'i64, int64(MaxBits), "a bit field has 1 to " & $MaxBits & " bits")
  of ImportcP, ImportcppP, ExportcP: children c, n, "R?"
  of HeaderP, AttrP: children c, n, "R"
  of IntrinsicP: children c, n, "R"
  of InlineP, NoinlineP, SelectanyP, NodeclP, ErrsP, StaticP, PackedP: children c, n, ""
  of WasP: children c, n, "_"
  else: discard      # nothing reads their parts

proc pragmas(c: var Checker; n: Cursor) =
  if n.kind == DotToken: return
  if n.substructureKind != PragmasU:
    expected(c, n, "`(pragmas ...)` or `.`")
    return
  var k = sub(n)
  while k.hasMore and not failed(c):
    pragma c, k
    skip k

proc qualifier(c: var Checker; n: Cursor) =
  ## `(atomic)`, `(ro)`, `(restrict)`, `(cppref)`, or a pragma as in `(f 64 (importc "long double"))`.
  if n.typeQual != NoQualifier: children c, n, ""
  elif n.pragmaKind != NoPragma: pragma c, n
  else: fail c, n, brief(c, n) & " is no qualifier of a type like `(ro)` or `(atomic)`"

proc parameters(c: var Checker; n: Cursor; declares: bool) =
  if n.kind == DotToken: return
  if n.kind != TagLit or n.typeKind != ParamsT:
    expected(c, n, "`(params ...)` or `.`")
    return
  var seen: seq[SymId] = @[]
  var k = sub(n)
  while k.hasMore and not failed(c):
    if k.substructureKind != ParamU:
      expected(c, k, "`(param :NAME PRAGMAS TYPE)`")
      return
    children c, k, "DPT"
    if failed(c): return
    let s = symId(sub(k), c.pool)
    for old in seen:
      if old == s: fail c, sub(k), "two parameters have the name " & brief(c, sub(k))
    if failed(c): return
    seen.add s
    if declares: declare c, sub(k)
    skip k

proc ranges(c: var Checker; n: Cursor) =
  if n.kind != TagLit or n.substructureKind != RangesU:
    expected(c, n, "`(ranges VALUE ...)`")
    return
  var k = sub(n)
  if not k.hasMore:
    fail(c, n, "`(ranges)` names no value")
    return
  while k.hasMore and not failed(c):
    if k.substructureKind == RangeU: children c, k, "XX"
    else: expr c, k
    skip k

proc members(c: var Checker; first: Cursor)

proc unionBranch(c: var Checker; n: Cursor) =
  var k = sub(n)
  if n.substructureKind == OfU:
    if not k.hasMore:
      fail(c, n, "a branch of a union is `(of (ranges ...) (object . ...)|.)`")
      return
    ranges c, k
    skip k
  if failed(c): return
  if not k.hasMore:
    fail(c, n, "the branch " & brief(c, n) & " of a union has no body, write `.` for an empty one")
    return
  if k.kind != DotToken:
    if k.typeKind != ObjectT:
      expected(c, k, "`(object . ...)` or `.` as the body of a branch of a union")
      return
    typ c, k
  skip k
  if k.hasMore: fail c, k, "the branch " & brief(c, n) & " of a union has a part too many: " & brief(c, k)

proc members(c: var Checker; first: Cursor) =
  ## The fields of an object or union. Those of objects and unions without a name inside of it are fields of the
  ## object around them, so one name can only be there once.
  var k = first
  while k.hasMore and not failed(c):
    if k.substructureKind == FldU:
      children c, k, "DPT"
      if not failed(c): declare c, sub(k)
    elif k.kind == TagLit and k.typeKind in {ObjectT, UnionT}:
      var inner = sub(k)
      if k.typeKind == ObjectT:
        if not inner.hasMore or inner.kind != DotToken:
          fail(c, k, "an object inside of an object has no parent, its first part is `.`")
          return
        skip inner
      members c, inner
    elif k.kind == TagLit and k.substructureKind in {OfU, ElseU}: unionBranch c, k
    else: expected c, k, "a field `(fld :NAME PRAGMAS TYPE)`, an `(object . ...)` or a `(union ...)`"
    skip k

proc objectType(c: var Checker; n: Cursor) =
  var k = sub(n)
  if n.typeKind == ObjectT:
    if not k.hasMore:
      fail(c, n, "an object starts with its parent type or `.`: `(object . (fld ...) ...)`")
      return
    if k.kind != DotToken and k.kind != Symbol:
      expected(c, k, "the name of the parent type or `.`")
      return
    skip k
  openScope c
  members c, k
  closeScope c

proc typ(c: var Checker; n: Cursor) =
  if n.kind == Symbol: return
  if n.kind != TagLit:
    expected(c, n, "a type")
    return
  case n.typeKind
  of IT, UT, FT, CT: children c, n, "IQ*"
  of BoolT: children c, n, "Q*"
  of VoidT: children c, n, ""
  of VarargsT: children c, n, "T?"
  of PtrT, AptrT: children c, n, "TQ*"
  of FlexarrayT: children c, n, "T"
  of ArrayT: children c, n, "TX"
  of ProctypeT: children c, n, "_M.TP"      # the compiler has `(notnil)` in the first part before Leng
  of EnumT: children c, n, "TF+"
  of ObjectT, UnionT: objectType c, n
  of ParamsT, NoType: expected c, n, "a type"

proc constructor(c: var Checker; n: Cursor) =
  var k = sub(n)
  if not k.hasMore:
    fail(c, n, "an object constructor starts with its type: `(oconstr TYPE (kv NAME EXPR) ...)`")
    return
  typ c, k
  skip k
  while k.hasMore and not failed(c):
    if k.substructureKind == KvU: children c, k, "YXU?"
    else: expr c, k
    skip k

proc exprShape(e: LengExpr): string =
  case e
  of SufC: "AW"
  of AtC, PatC, EqC, NeqC, LeC, LtC: "XX"
  of AndC, OrC: "CC"
  of DerefC, AddrC, HaddrC: "XQ*"
  of DotC: "XYU?R?"
  of ParC: "X"
  of NotC: "C"
  of NilC, InfC, NeginfC, NanC: "T?"
  of FalseC, TrueC, OvfC, ErrvC: ""
  of NegC, BitnotC, CastC, ConvC: "TX"
  of SizeofC, AlignofC: "T"
  of OffsetofC: "TY"
  of AconstrC: "TX*"
  of AddC, SubC, MulC, ShrC, ShlC, BitandC, BitorC, BitxorC: "TXX"
  of DivC, ModC: "TXXE?"
  of CallC: "XX*"
  of InstrC: "YG*"
  of BaseobjC: "TUX"
  of DefinedC: "R+"
  of OconstrC, NoExpr: ""

proc expr(c: var Checker; n: Cursor) =
  case n.kind
  of Symbol, IntLit, UIntLit, FloatLit, CharLit, StrLit: discard
  of TagLit:
    let e = n.exprKind
    if e == OconstrC: constructor c, n
    elif e == NotC and sub(n).hasMore and sub(n).stmtKind == LabS: children c, n, "BY"
    elif e != NoExpr: children c, n, exprShape(e)
    elif n.stmtKind == OnerrS: children c, n, ".SXX*"
    else: fail c, n, brief(c, n) & " is no expression"
  else: expected c, n, "an expression"

proc one(c: var Checker; n: Cursor; code: char) =
  ## A part that is there and not empty.
  case code
  of 'D':
    if n.kind != SymbolDef: expected c, n, "a new name like `:x.0`"
  of 'Y':
    if n.kind != Symbol: expected c, n, "a name like `x.0`"
  of 'I':
    if not isInt(n): expected c, n, "a number"
  of 'U': discard number(c, n, 0'i64, high(int64), "the number cannot be negative")
  of 'R':
    if n.kind != StrLit: expected c, n, "a string"
  of 'W':
    if n.kind != StrLit and n.kind != Ident: expected c, n, "a suffix like \"i32\""
  of 'A':
    if n.kind notin {IntLit, UIntLit, FloatLit, CharLit, StrLit}: expected c, n, "a literal"
  of 'X', 'V': expr c, n
  of 'C':
    if n.kind == StrLit: fail c, n, "a string cannot be a condition: " & brief(c, n)
    else: expr c, n
  of 'G':
    if n.kind != Ident: expr c, n
  of 'L': place c, n
  of 'T': typ c, n
  of 'S': stmt c, n
  of 'P': pragmas c, n
  of 'M': parameters c, n, false
  of 'Q':
    if n.kind != TagLit: expected c, n, "a qualifier like `(ro)`"
    else: qualifier c, n
  of 'F':
    if n.substructureKind != EfldU: expected c, n, "`(efld :NAME NUMBER)`"
    else: children c, n, "DI"
  of 'N': ranges c, n
  of 'B': children c, n, ""       # the `(lab)` in front of a flag
  of 'O': discard                 # a body, the caller looks at it
  of 'E': fail c, n, "only `.` can stand here, not " & brief(c, n)
  else: discard      # `_`: a part that nothing reads

proc children(c: var Checker; n: Cursor; shape: string) =
  ## Checks the parts of the node `n` against its form.
  var k = sub(n)
  if isEscapedTag(n): skip k
  var i = 0
  while i < shape.len and not failed(c):
    let dotOk = shape[i] == '.'
    if dotOk: inc i
    let code = shape[i]
    inc i
    var repeat = ' '
    if i < shape.len and shape[i] in {'?', '*', '+'}:
      repeat = shape[i]
      inc i
    let isLast = i >= shape.len
    var count = 0
    while k.hasMore and not failed(c):
      let empty = k.kind == DotToken and (dotOk or code in {'P', 'M', '_', 'E', 'O'})
      if repeat != ' ' and not isLast and not empty and not fits(k, code): break
      if not empty:
        if k.kind == DotToken: expected c, k, partName(code)
        else: one c, k, code
      inc count
      skip k
      if repeat == ' ' or repeat == '?': break
    if failed(c): return
    if count == 0 and repeat in {' ', '+'}:
      fail(c, n, brief(c, n) & " has too few parts, its form is " & formOf(tagOf(c, n), shape))
      return
  if not failed(c) and k.hasMore:
    fail c, k, brief(c, n) & " has a part too many, " & brief(c, k) & ". Its form is " & formOf(tagOf(c, n), shape)

proc body(c: var Checker; n: Cursor) =
  ## The statements of a branch or of a loop.
  if n.kind != DotToken: stmt c, n

proc list(c: var Checker; n: Cursor; isLoop: bool) =
  ## `(stmts ...)` and `(scope ...)`. Only the body of a loop ends in a `continue`.
  openScope c
  var k = sub(n)
  while k.hasMore and not failed(c):
    if k.kind == TagLit and k.stmtKind == ContinueS:
      var next = k
      skip next
      if not isLoop or next.hasMore:
        fail c, k, "`(continue ...)` can only be the last statement of the body of a `(loop ...)`"
      else: children c, k, ".C"
    elif k.kind != DotToken: stmt c, k
    skip k
  closeScope c

proc ifStmt(c: var Checker; n: Cursor) =
  const Form = "`(if (elif EXPR STMT)+ (else STMT)?)`"
  var k = sub(n)
  if not k.hasMore or k.substructureKind != ElifU:
    fail(c, n, "an `if` starts with an `elif` branch, its form is " & Form)
    return
  var elseSeen = false
  while k.hasMore and not failed(c):
    if elseSeen:
      fail(c, k, "the `else` is the last branch of an `if`, but " & brief(c, k) & " follows it")
      return
    if k.substructureKind == ElifU: children c, k, "C.S"
    elif k.substructureKind == ElseU:
      children c, k, ".S"
      elseSeen = true
    else:
      fail(c, k, brief(c, k) & " is no branch of an `if`, its form is " & Form)
      return
    skip k

proc caseStmt(c: var Checker; n: Cursor) =
  const Form = "`(case EXPR (of (ranges VALUE+) STMT)* (else STMT)?)`"
  var k = sub(n)
  if not k.hasMore:
    fail(c, n, "a `case` has no value to select by, its form is " & Form)
    return
  expr c, k
  skip k
  var elseSeen = false
  inc c.breakable
  while k.hasMore and not failed(c):
    if elseSeen:
      fail(c, k, "the `else` is the last branch of a `case`, but " & brief(c, k) & " follows it")
      return
    if k.substructureKind == OfU: children c, k, "N.S"
    elif k.substructureKind == ElseU:
      children c, k, ".S"
      elseSeen = true
    else:
      fail(c, k, brief(c, k) & " is no branch of a `case`, its form is " & Form)
      return
    skip k
  dec c.breakable

proc loopStmt(c: var Checker; n: Cursor) =
  let k = sub(n)
  var rest = k
  if k.hasMore: skip rest
  if not k.hasMore or k.stmtKind != StmtsS or rest.hasMore:
    fail(c, n, "the form of a loop is `(loop (stmts STMT* (continue EXPR|.)))`")
    return
  inc c.breakable
  list c, k, true
  dec c.breakable

proc whileStmt(c: var Checker; n: Cursor) =
  children c, n, "CO"
  if failed(c): return
  var k = sub(n)
  skip k
  inc c.breakable
  body c, k
  dec c.breakable

proc local(c: var Checker; n: Cursor; shape: string) =
  ## A declaration of a variable in a proc. Its value does not see the new name yet.
  children c, n, shape
  if not failed(c) and c.inProc: declare c, sub(n)

proc label(c: var Checker; n: Cursor) =
  children c, n, "D"
  if failed(c): return
  let s = symId(sub(n), c.pool)
  if c.labels.hasKey(s): fail c, sub(n), "the label " & brief(c, sub(n)) & " is there twice"
  else: c.labels[s] = true

proc stmt(c: var Checker; n: Cursor) =
  if n.kind != TagLit:
    expected(c, n, "a statement")
    return
  case n.stmtKind
  of NoStmt: fail c, n, brief(c, n) & " is no statement"
  of CallS: children c, n, "XX*"
  of InstrS: children c, n, "YG*"
  of OnerrS: children c, n, ".SXX*"
  of AsgnS: children c, n, "LX"
  of KeepovfS: children c, n, "XL"
  of DiscardS: children c, n, "X"
  of RetS: children c, n, ".X"
  of EmitS: children c, n, "X+"
  of StmtsS, AlwaysS, ScopeS: list c, n, false
  of VarS, GvarS, TvarS: local c, n, "DP.T.X"
  of ConstS: local c, n, "DPTX"
  of MflagS, VflagS: local c, n, "D"
  of IfS: ifStmt c, n
  of IteS: children c, n, "C.S.S?.S?R?"
  of WhileS: whileStmt c, n
  of LoopS: loopStmt c, n
  of CaseS: caseStmt c, n
  of ContinueS: fail c, n, "`(continue ...)` can only be the last statement of the body of a `(loop ...)`"
  of BreakS:
    children c, n, ""
    if not failed(c) and c.breakable == 0: fail c, n, "`(break)` outside of `while`, `loop` and `case`"
  of LabS: label c, n
  of JmpS: children c, n, "Y"
  of JtrueS: children c, n, "Y+"
  of TryS: children c, n, ".S.S.S"
  of RaiseS: children c, n, ".X"
  of ProcS, TypeS: fail c, n, "a " & tagOf(c, n) & " cannot be declared inside of a proc or a statement"

proc procDecl(c: var Checker; n: Cursor) =
  children c, n, "DM.TPO"
  if failed(c): return
  var k = sub(n)
  skip k
  c.inProc = true
  c.breakable = 0
  c.labels = initTable[SymId, bool]()
  openScope c
  parameters c, k, true
  skip k
  skip k
  skip k
  if not failed(c) and k.kind != DotToken:
    if k.stmtKind != StmtsS: expected c, k, "`(stmts ...)` or `.` as the body of a proc"
    else: list c, k, false
  closeScope c
  c.inProc = false

const TopLevelStatements* = {DiscardS, AsgnS, KeepovfS, ScopeS, IfS, WhileS, CaseS, LabS, JmpS, TryS, RaiseS, CallS,
                             OnerrS}
  ## What `lengc` moves into the code that runs before `main`.

proc topLevel(c: var Checker; n: Cursor) =
  if n.kind != TagLit:
    expected(c, n, "a declaration")
    return
  let k = n.stmtKind
  if k == ProcS: procDecl c, n
  elif k == TypeS: children c, n, "DPT"
  elif k in {GvarS, TvarS, VarS}: children c, n, "DP.T.X"
  elif k == ConstS: children c, n, "DPTX"
  elif k == EmitS: children c, n, "X+"
  elif k == StmtsS:
    var x = sub(n)
    while x.hasMore and not failed(c):
      topLevel c, x
      skip x
  elif k in TopLevelStatements: stmt c, n
  elif k == NoStmt: fail c, n, brief(c, n) & " is no declaration and no statement"
  else: fail c, n, brief(c, n) & " cannot stand outside of a proc"

proc problemIn*(c: var Checker; n: Cursor; at: var Cursor): string =
  ## What is wrong with the declaration or statement `n` of a module, or "". `at` gets the node with the problem.
  c.what = ""
  topLevel c, n
  result = c.what
  if result.len > 0: at = c.at
