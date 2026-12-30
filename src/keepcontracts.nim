## For `--contracts`: writes tests of the contracts into the checked source of the modules, the files `*.s.nif`.
##
## The compiler has proven some contracts, takes others for granted and leaves some `requires` to a check while the program
## runs. Nothing of this is in the Leng files. So a proc with contracts gets another name here, and the old name
## belongs to a new proc that tests the clauses and calls it:
##
##   proc clamp(x: int): int {.requires: x > -9, ensures: result >= 0.}      # as written
##
##   proc clamp(x: int): int {.noinline.} =
##     if not (x > -9): broken1(x)
##     result = plain(x)
##     if not (result >= 0): broken2(result)
##
## All this is text of the compiler's own form, so the clause runs as part of the program. The procs `broken` get the
## values that the clause names. lengi knows them by their names, see `contracts.nim`, and their bodies are empty.
##
## An iterator is always inlined, so its `ensures` is tested before each `yield`, and its `requires` by a proc that is called
## before the loop. `assume`, `assert` and `invariant` are tested where they are. Contracts of the standard library are
## tested only for calls in the code of the program: these calls get a proc of their own, and the library keeps its procs.
##
## With `--weak-contracts` the new proc also has wrong results to choose from, see `addChange`.

import std / [syncio, tables, sets, strutils, dirs, paths, files]
import modules, values, varparams, messages, contracts
from keephooks import rewriteOrRaise

type
  Tag = enum
    ## The first tags of the pool, in this order.
    StmtsT = "stmts", ScopeT = "scope", ProcT = "proc", FuncT = "func", MethodT = "method", ConverterT = "converter",
    IteratorT = "iterator", TemplateT = "template", MacroT = "macro", TypeT = "type", ParamsT = "params",
    ParamT = "param", TypeVarsT = "typevars", PragmasT = "pragmas", RequiresT = "requires", EnsuresT = "ensures",
    AssumeT = "assume", AssertT = "assert", InvariantT = "invariant", ExprT = "expr", ResultT = "result",
    YieldT = "yld",
    RetT = "ret", CallT = "call", CmdT = "cmd", InfixT = "infix", PrefixT = "prefix", HcallT = "hcall",
    ForT = "for", AndT = "and", OrT = "or", NotT = "not", EqT = "eq", NeqT = "neq", LeT = "le", LtT = "lt",
    HderefT = "hderef", HaddrT = "haddr", MutT = "mut", OutT = "out", LentT = "lent", SinkT = "sink", IntT = "i",
    UIntT = "u", FloatT = "f", CharT = "c", BoolT = "bool", VarT = "var", LetT = "let", GvarT = "gvar", GletT = "glet",
    CursorT = "cursor", AsgnT = "asgn", IteT = "ite", DotT = "dot", DdotT = "ddot", ConvT = "conv",
    HconvT = "hconv", SufT = "suf", AddT = "add", SubT = "sub", MulT = "mul", DivT = "div", ModT = "mod",
    InlineT = "inline", NoInlineT = "noinline", ImportcT = "importc", ImportcppT = "importcpp", HeaderT = "header",
    DynlibT = "dynlib", NodeclT = "nodecl", ExportcT = "exportc", NoDestroyT = "nodestroy", MagicT = "magic",
    AtT = "at", PatT = "pat", EnumT = "enum", EfldT = "efld", TrueT = "true", FalseT = "false",
    AssemblerT = "assembler", NoReturnT = "noreturn", BaseT = "base", ErrorT = "error", VarargsT = "varargs",
    ProcTypeT = "proctype", LoopT = "loop", TryT = "try", CaseT = "case", IfT = "if", WhileT = "while",
    BlockT = "block", CommentT = "comment", OtherT = " "

  Routine = object
    name, params, answer, pragmas, body: Cursor

  Module = object
    routines: Table[SymId, Cursor]

  Names = object
    ## What the names in a clause stand for where it is tested.
    results: HashSet[SymId]        ## each clause declares its own `result`
    answer: Cursor                 ## the type of the result
    resultName: string
    olds: seq[string]              ## the variables with the values of `old`, in the order of the clause
    raw: bool                      ## the compiler has not marked where a `var` parameter is read

  Shown = object
    ## A value for the report.
    name: string
    typ: Cursor
    symbol: string                 ## of the variable
    isVar: bool                    ## the variable has the address of the value

  Ensured = object
    ## The clauses of `ensures` of a routine, with the variables for `old`.
    clauses: seq[Cursor]
    names: seq[Names]
    olds: seq[seq[Shown]]
    answer: Cursor
    owner: string

  Kept = object
    ## A `var` parameter and the variable with its value before the call.
    param, variable: string
    typ: Cursor

  Keeper = object
    weak: bool                     ## for `--weak-contracts`: with wrong results to choose from
    types: Table[SymId, Cursor]    ## that the module declares
    pool: Pool
    tags: TagPool
    module, folder, library: string
    bufs: seq[TokenBuf]
    own: Module
    others: Table[string, Module]
    locals, globals: Table[SymId, Cursor]    ## the types of the variables
    yields: Ensured                ## of the iterator around the code
    inLibrary: bool                ## the code is a copy from the library, only `yield` is changed
    late: TokenBuf                 ## new declarations
    checked: Table[SymId, string]  ## the procs that test calls of the library
    entries: Table[SymId, string]  ## those that test the start of an iterator
    list: string                   ## see `readContracts`
    count: int                     ## of new names

const
  Routines = {ProcT, FuncT, MethodT, ConverterT, IteratorT}
  Calls = {CallT, CmdT, InfixT, PrefixT, HcallT}
  Clauses = {RequiresT, EnsuresT, AssumeT}
  Comparisons = {EqT, NeqT, LeT, LtT}
  Scalars = {Tag.IntT, UIntT, FloatT, CharT, BoolT}
  Indirect = {MutT, OutT, LentT}
  ForC = {ImportcT, ImportcppT, HeaderT, DynlibT, NodeclT}
  Statements = {StmtsT, ScopeT, LoopT, TryT, CaseT, IfT, WhileT, ForT, BlockT, IteT} + Routines
  Answer = "result`lengi.0"

proc tag(k: Keeper; n: Cursor): Tag =
  if n.kind != TagLit: return OtherT
  let id = int(uint32(n.cursorTagId))
  result = if id <= ord(OtherT): Tag(id - 1) else: OtherT

template node(k: Keeper; b: var TokenBuf; t: Tag; info: NifLineInfo; body: untyped) {.untyped.} =
  b.openTag TagId(uint32(ord(t) + 1))
  b.appendLineInfo info
  body
  b.closeTag()

proc dots(b: var TokenBuf; n: int) =
  for _ in 1 .. n: b.addDotToken()

proc addAll(b, more: var TokenBuf) =
  if more.len == 0: return
  var n = beginRead(more)
  while n.hasMore:
    b.addSubtree n
    skip n

proc use(b: var TokenBuf; symbol: string; info: NifLineInfo) =
  b.addSymUse symbol
  b.appendLineInfo info

proc leaf(k: Keeper; b: var TokenBuf; t: Tag; info: NifLineInfo) =
  node k, b, t, info: discard

proc define(b: var TokenBuf; symbol: string; info: NifLineInfo) =
  b.addSymDef symbol
  b.appendLineInfo info

proc fileOf(k: Keeper; n: Cursor): string =
  let info = rawLineInfo(n)
  result = if info.isValid: k.pool.filenames[info.file] else: ""

proc isLibrary(k: Keeper; n: Cursor): bool = libraryPart(fromStart(fileOf(k, n))) >= 0

proc nameIn(symbol: string): string =
  ## Without the numbers and the module.
  result = symbol
  for i in 1 ..< symbol.len - 1:
    if symbol[i] == '.' and symbol[i+1] in {'0'..'9'}: return symbol.substr(0, i - 1)

proc shownName(symbol: string): string =
  ## Without what the compiler or this module has added to it.
  result = nameIn(symbol)
  let i = result.find('`')
  if i > 0: result = result.substr(0, i - 1)

proc newName(k: var Keeper; what: string): string =
  inc k.count
  result = "lengi" & what & "." & $k.count

proc routine(k: Keeper; decl: Cursor): Routine =
  ## `(proc NAME EXPORT PATTERN TYPEVARS PARAMS RESULT PRAGMAS EFFECTS BODY)`
  var n = sub(decl)
  result = Routine(name: n, params: n, answer: n, pragmas: n, body: n)
  for _ in 1 .. 4: skip n
  result.params = n
  skip n
  result.answer = n
  skip n
  result.pragmas = n
  skip n
  skip n
  result.body = n

proc hasPragma(k: Keeper; r: Routine; some: set[Tag]): bool =
  result = false
  if tag(k, r.pragmas) != PragmasT: return
  var n = sub(r.pragmas)
  while n.hasMore:
    if tag(k, n) in some: return true
    skip n

proc clauses(k: Keeper; r: Routine): seq[Cursor] =
  result = @[]
  if tag(k, r.pragmas) != PragmasT: return
  var n = sub(r.pragmas)
  while n.hasMore:
    if tag(k, n) in Clauses: result.add n
    skip n

proc isGeneric(k: Keeper; decl: Cursor): bool =
  var n = sub(decl)
  for _ in 1 .. 3: skip n
  result = tag(k, n) == TypeVarsT

proc collect(k: Keeper; n: Cursor; dest: var Table[SymId, Cursor]) =
  if n.kind != TagLit: return
  let t = tag(k, n)
  if t in Routines and sub(n).kind == SymbolDef: dest[symId(sub(n), k.pool)] = n      # not an anonymous one
  if t == TypeT: return
  var c = sub(n)
  while c.hasMore:
    collect k, c, dest
    skip c

proc collectTypes(k: Keeper; n: Cursor; dest: var Table[SymId, Cursor]) =
  ## Of the variables, without those of nested routines.
  let t = tag(k, n)
  if n.kind != TagLit or t == TypeT: return
  var c = sub(n)
  if t in {ParamT, ResultT, VarT, LetT, GvarT, GletT, CursorT} and c.kind == SymbolDef:
    let s = symId(c, k.pool)
    var typ = c
    for _ in 1 .. 3: skip typ
    dest[s] = typ
  while c.hasMore:
    if tag(k, c) notin Routines: collectTypes k, c, dest
    skip c

proc typesWith(k: Keeper; n: Cursor): Table[SymId, Cursor] =
  ## The known variables and those of the routine or of its parameters.
  result = k.locals
  collectTypes k, n, result

proc load(k: var Keeper; file: string): Cursor =
  k.bufs.add parseFromFile(file, 1000, k.pool, k.tags, denseLineInfo = true)
  result = beginRead(k.bufs[k.bufs.len-1])

proc findRoutine(k: var Keeper; s: SymId): Cursor =
  ## A nil cursor when there is none.
  let module = symModule(k.pool, s)
  if module.len == 0 or module == k.module: return k.own.routines.getOrDefault(s, default(Cursor))
  if not k.others.hasKey(module):
    var m = Module(routines: initTable[SymId, Cursor]())
    for folder in [k.folder, k.library]:
      let file = folder & "/" & module & ".s.nif"
      if m.routines.len == 0 and folder.len > 0 and fileExists(path(file)): collect k, load(k, file), m.routines
    k.others[module] = m
  result = k.others.getOrQuit(module).routines.getOrDefault(s, default(Cursor))

# the text of a clause

proc written(k: Keeper; n: Cursor): string =
  ## A value in the words of the program, "" if that is not simple.
  case n.kind
  of Symbol: return shownName(symName(n, k.pool))
  of IntLit: return $intVal(n)
  of UIntLit: return $uintVal(n)
  of StrLit: return "\"" & strVal(n, k.pool) & "\""
  of CharLit: return "'" & $charLit(n) & "'"
  of TagLit: discard
  else: return ""
  var c = sub(n)
  if not c.hasMore: return ""
  let t = tag(k, n)
  case t
  of HderefT, HaddrT, SufT: result = written(k, c)
  of ExprT:
    var last = c
    while c.hasMore:
      last = c
      skip c
    result = written(k, last)
  of DotT, DdotT:
    result = written(k, c)
    skip c
    if result.len > 0: result.add "." & written(k, c)
  of ConvT, HconvT:
    skip c
    result = written(k, c)
  of AddT, SubT, MulT, DivT, ModT:
    skip c
    let a = written(k, c)
    skip c
    let b = written(k, c)
    let sign = case t
               of AddT: " + "
               of SubT: " - "
               of MulT: " * "
               of DivT: " div "
               else: " mod "
    result = if a.len > 0 and b.len > 0: a & sign & b else: ""
  of CallT, CmdT, InfixT, PrefixT, HcallT:
    let name = written(k, c)
    skip c
    var list = ""
    while c.hasMore:
      let one = written(k, c)
      if one.len == 0: return ""
      if list.len > 0: list.add ", "
      list.add one
      skip c
    result = if name == "len": list & ".len"
             elif name.len > 0 and name[0] in {'a'..'z', 'A'..'Z'}: name & "(" & list & ")"
             else: ""
  else: result = ""

proc sourceText(k: Keeper; clause: Cursor): string =
  ## The clause as in the source, on one line. The position is that of `requires` and the like.
  result = ""
  let info = rawLineInfo(clause)
  var text = ""
  try: text = readFile(fromStart(fileOf(k, clause)))
  except: return
  var i = 0
  for _ in 2 .. int(info.line):
    while i < text.len and text[i] != '\n': inc i
    inc i
  i += int(info.col)
  let word = $tag(k, clause)
  if not text.continuesWith(word, i):       # an `assume` that was a `requires`
    if not text.continuesWith("requires", i): return
    i += "requires".len - word.len
  i += word.len
  while i < text.len and text[i] in {' ', ':', '\n'}: inc i
  var depth = 0
  while i < text.len:
    let c = text[i]
    if c in {'(', '['}: inc depth
    elif c in {')', ']'}: dec depth
    if depth < 0 or c == '}' or depth == 0 and c == ',' or depth == 0 and text.continuesWith(".}", i): break
    if c in {' ', '\n'}:
      if result.len > 0 and result[result.len-1] != ' ': result.add ' '
    else: result.add (if c == '\t': ' ' else: c)
    inc i
  result = result.strip()
  if result.len > 2 and result[0] == '(' and result[result.len-1] == ')':
    var open = 0
    for at in 0 ..< result.len - 1:
      open += ord(result[at] == '(') - ord(result[at] == ')')
      if open == 0: return
    result = result.substr(1, result.len - 2)

# clauses

proc propositionOf(k: Keeper; clause: Cursor; names: var Names): Cursor =
  ## `(ensures (expr (result ..) E))` with the names of the result noted.
  result = sub(clause)
  while tag(k, result) == ExprT:
    var c = sub(result)
    var last = c
    while c.hasMore:
      if tag(k, c) == ResultT: names.results.incl symId(sub(c), k.pool)
      last = c
      skip c
    result = last

proc isOld(k: Keeper; n: Cursor): bool =
  ## A call of `old` of `system` or `std/leanspec`.
  result = false
  if tag(k, n) in Calls:
    let head = sub(n)
    if head.kind == Symbol:
      let name = symName(head, k.pool)
      result = name.startsWith("old.0.sys") or name.startsWith("old.0.I") or name.startsWith("old.0.lea")

proc problemIn(k: var Keeper; n: Cursor): string =
  ## Why the clause cannot be tested, or "".
  result = ""
  if n.kind != TagLit: return
  let t = tag(k, n)
  if t in Statements: return "it has statements"
  var c = sub(n)
  if t in Calls and c.kind == Symbol:
    let decl = findRoutine(k, symId(c, k.pool))
    if not cursorIsNil(decl):
      let params = routine(k, decl).params
      if tag(k, params) == ParamsT:
        var p = sub(params)
        while p.hasMore:
          var typ = sub(p)
          for _ in 1 .. 3: skip typ
          if tag(k, typ) in {MutT, OutT}: return "it calls a proc with a var parameter"
          skip p
  while c.hasMore and result.len == 0:
    result = problemIn(k, c)
    skip c

proc typeOf(k: Keeper; s: SymId; names: Names): Cursor =
  if names.results.contains(s): return names.answer
  result = k.locals.getOrDefault(s, default(Cursor))
  if cursorIsNil(result): result = k.globals.getOrDefault(s, default(Cursor))

proc isOpenArray(k: Keeper; typ: Cursor): bool =
  ## `var openArray` is the type `MutOpenArray` in newer compilers and `(mut openArray)` in older ones.
  if typ.kind != Symbol: return false
  let name = symName(typ, k.pool)
  result = name.startsWith("openArray.0.") or name.startsWith("MutOpenArray.0.")

proc isAddress(k: Keeper; typ: Cursor): bool =
  ## A `var openArray` is passed as it is.
  tag(k, typ) in Indirect and not isOpenArray(k, sub(typ))

proc returnsAddress(k: var Keeper; call: Cursor): bool =
  let head = sub(call)
  result = false
  if head.kind == Symbol:
    let decl = findRoutine(k, symId(head, k.pool))
    result = not cursorIsNil(decl) and isAddress(k, routine(k, decl).answer)

proc isSplit(k: Keeper; decl: Cursor): bool

proc copyValue(k: var Keeper; b: var TokenBuf; n: Cursor; names: var Names) =
  ## Of a clause, with the names of the place where it is tested.
  let info = rawLineInfo(n)
  if n.kind == Symbol:
    let s = symId(n, k.pool)
    let typ = typeOf(k, s, names)
    let name = if names.results.contains(s): names.resultName else: symName(n, k.pool)
    if names.raw and not cursorIsNil(typ) and isAddress(k, typ): node(k, b, HderefT, info, b.use(name, info))
    else: b.use name, info
    return
  if n.kind != TagLit:
    b.addSubtree n
    return
  if isOld(k, n) and names.olds.len > 0:
    b.use names.olds[0], info
    names.olds.delete 0
    return
  let t = tag(k, n)
  let wraps = names.raw and t in Calls and returnsAddress(k, n)
  if wraps:
    b.openTag TagId(uint32(ord(HderefT) + 1))
    b.appendLineInfo info
  b.openTag n.cursorTagId
  b.appendLineInfo info
  var c = sub(n)
  if t in Calls and c.kind == Symbol:      # the test of a clause tests no other ones
    let decl = findRoutine(k, symId(c, k.pool))
    if symModule(k.pool, symId(c, k.pool)) == k.module and not cursorIsNil(decl) and isSplit(k, decl):
      b.use derived(symName(c, k.pool), "plain"), rawLineInfo(c)
      skip c
  let raw = names.raw
  if t == HderefT: names.raw = false
  if t in {DotT, DdotT}:
    copyValue k, b, c, names
    skip c
    while c.hasMore:
      b.addSubtree c
      skip c
  while c.hasMore:
    copyValue k, b, c, names
    skip c
  names.raw = raw
  b.closeTag()
  if wraps: b.closeTag()

proc variable(k: var Keeper; b: var TokenBuf; name: string; typ: Cursor; info: NifLineInfo) =
  node k, b, VarT, info:
    b.define name, info
    dots b, 2
    b.addSubtree typ
    dots b, 1

proc isPlainValue(k: Keeper; n: Cursor): bool =
  ## A literal or a variable, which the report shows anyway.
  if n.kind != TagLit: return true
  case tag(k, n)
  of ExprT, HderefT, SufT, HconvT, ConvT:
    var c = sub(n)
    var last = c
    while c.hasMore:
      last = c
      skip c
    result = tag(k, n) == SufT or isPlainValue(k, last)
  else: result = isOld(k, n)

proc side(k: var Keeper; vars, b: var TokenBuf; n, typ: Cursor; names: var Names; shown: var seq[Shown]): string =
  ## One side of a comparison. If it is computed, a variable keeps it for the report.
  result = ""
  let text = if isPlainValue(k, n): "" else: written(k, n)
  if text.len == 0 or tag(k, typ) notin Scalars: return
  for s in shown:
    if s.name == text: return
  result = newName(k, "V")
  let info = rawLineInfo(n)
  variable k, vars, result, typ, info
  node k, b, AsgnT, info:
    b.use result, info
    copyValue k, b, n, names
  shown.add Shown(name: text, typ: typ, symbol: result, isVar: false)

proc compute(k: var Keeper; vars, b: var TokenBuf; n: Cursor; dest: string; names: var Names; shown: var seq[Shown]) =
  ## Statements that store the truth value of the clause. `vars` gets the variables for them.
  let info = rawLineInfo(n)
  let t = tag(k, n)
  case t
  of AndT, OrT:
    var c = sub(n)
    compute k, vars, b, c, dest, names, shown
    skip c
    node k, b, IteT, info:
      if t == OrT:
        node k, b, NotT, info: b.use dest, info
      else: b.use dest, info
      node k, b, ScopeT, info: compute k, vars, b, c, dest, names, shown
      dots b, 1
  of ExprT: compute k, vars, b, sub(n), dest, names, shown
  of EqT, NeqT, LeT, LtT:
    let typ = sub(n)
    var x = typ
    skip x
    var y = x
    skip y
    let left = side(k, vars, b, x, typ, names, shown)
    let right = side(k, vars, b, y, typ, names, shown)
    node k, b, AsgnT, info:
      b.use dest, info
      b.openTag n.cursorTagId
      b.appendLineInfo info
      b.addSubtree typ
      if left.len > 0: b.use left, info
      else: copyValue k, b, x, names
      if right.len > 0: b.use right, info
      else: copyValue k, b, y, names
      b.closeTag()
  else:
    node k, b, AsgnT, info:
      b.use dest, info
      copyValue k, b, n, names

proc addVariables(k: Keeper; n: Cursor; names: Names; shown: var seq[Shown]) =
  ## The variables in a clause.
  if n.kind == Symbol:
    let s = symId(n, k.pool)
    var typ = typeOf(k, s, names)
    if cursorIsNil(typ): return
    let name = shownName(symName(n, k.pool))
    for one in shown:
      if one.name == name: return
    let isVar = tag(k, typ) in Indirect
    if isVar or tag(k, typ) == SinkT: typ = sub(typ)
    # the report cannot show these
    if typ.kind == DotToken or tag(k, typ) in {ProcTypeT, VarargsT} or isOpenArray(k, typ): return
    let symbol = if names.results.contains(s): names.resultName else: symName(n, k.pool)
    shown.add Shown(name: name, typ: typ, symbol: symbol, isVar: isVar)
  elif n.kind == TagLit and not isOld(k, n):
    var c = sub(n)
    let t = tag(k, n)
    if t in Calls: skip c
    while c.hasMore:
      addVariables k, c, names, shown
      if t in {DotT, DdotT}: return
      skip c

proc addLate(k: var Keeper; symbol: string; shown: seq[Shown]; info: NifLineInfo) =
  ## The proc that gets the values of a clause that is false.
  var b = createTokenBuf(64, k.pool, k.tags)
  node k, b, ProcT, info:
    b.define symbol, info
    dots b, 3
    node k, b, ParamsT, info:
      for i in 0 ..< shown.len:
        node k, b, ParamT, info:
          b.define "value." & $i, info
          dots b, 2
          b.addSubtree shown[i].typ
          dots b, 1
    dots b, 1
    node k, b, PragmasT, info:
      leaf k, b, NoInlineT, info
    dots b, 1
    node k, b, StmtsT, info: dots b, 1
  k.late.addSubtree beginRead(b)

proc note(k: var Keeper; what, symbol, owner: string; clause: Cursor; more: seq[string]) =
  ## A line of the list for `readContracts`.
  let info = rawLineInfo(clause)
  var text = sourceText(k, clause)
  if text.len == 0: text = "..."
  var line = what
  for one in [symbol, owner, text, fileOf(k, clause), $info.line, $(info.col + 1'i32)]: line.add Separator & one
  for one in more: line.add Separator & one.replace("\t", " ").replace("\n", " ")
  k.list.add line & "\n"

proc addTest(k: var Keeper; b: var TokenBuf; clause: Cursor; kind, owner: string; start: Names; olds: seq[Shown]) =
  ## The statements that test the clause.
  var names = start
  let n = propositionOf(k, clause, names)
  let info = rawLineInfo(clause)
  var shown: seq[Shown] = @[]
  let truth = newName(k, "T")
  var vars, code = createTokenBuf(64, k.pool, k.tags)
  compute k, vars, code, n, truth, names, shown
  node k, b, ScopeT, info:
    node k, b, VarT, info:
      b.define truth, info
      dots b, 2
      leaf k, b, BoolT, info
      dots b, 1
    b.addAll vars
    b.addAll code
    var all: seq[Shown] = @[]
    addVariables k, n, names, all
    for s in olds: all.add s
    for s in shown: all.add s
    let symbol = "lengiBroken`" & newName(k, "") & "." & k.module
    var titles: seq[string] = @[]
    for s in all: titles.add s.name
    note k, kind, symbol, owner, clause, titles
    addLate k, symbol, all, info
    node k, b, IteT, info:
      node k, b, NotT, info: b.use truth, info
      node k, b, ScopeT, info:
        node k, b, CallT, info:
          b.use symbol, info
          for s in all:
            if s.isVar: node(k, b, HderefT, info, b.use(s.symbol, info))
            else: b.use s.symbol, info
      dots b, 1

proc addOldValues(k: var Keeper; b: var TokenBuf; n: Cursor; names: var Names; shown: var seq[Shown]) =
  ## Variables with the values of `old` at the start of the routine.
  if n.kind != TagLit: return
  if isOld(k, n):
    let info = rawLineInfo(n)
    let head = sub(n)
    let decl = findRoutine(k, symId(head, k.pool))
    if cursorIsNil(decl): return
    let typ = routine(k, decl).answer
    var value = head
    skip value
    let name = newName(k, "Old")
    node k, b, LetT, info:
      b.define name, info
      dots b, 2
      b.addSubtree typ
      copyValue k, b, value, names
    names.olds.add name
    shown.add Shown(name: written(k, n), typ: typ, symbol: name, isVar: false)
    return
  var c = sub(n)
  while c.hasMore:
    addOldValues k, b, c, names, shown
    skip c

# routines

proc isSplit(k: Keeper; decl: Cursor): bool =
  ## A routine of the program that gets a second version.
  let r = routine(k, decl)
  if tag(k, decl) == IteratorT or isGeneric(k, decl) or hasPragma(k, r, {MagicT, AssemblerT, ErrorT}): return false
  let list = clauses(k, r)
  if list.len == 0 or isLibrary(k, list[0]): return false
  let symbol = symName(r.name, k.pool)
  if symbol.startsWith("=") or r.body.kind == DotToken and not hasPragma(k, r, ForC): return false
  if tag(k, r.params) == ParamsT:
    var p = sub(r.params)
    while p.hasMore:
      var typ = sub(p)
      for _ in 1 .. 3: skip typ
      if tag(k, typ) == VarargsT: return false
      skip p
  result = not k.own.routines.hasKey(symId(k.pool, derived(symbol, "body")))

proc addHeader(k: var Keeper; b: var TokenBuf; decl: Cursor; symbol: string; without: set[Tag]; isNew: bool) =
  ## All in front of the body. `isNew`: a proc that tests.
  let info = rawLineInfo(decl)
  var n = sub(decl)
  b.define symbol, rawLineInfo(n)
  skip n
  for i in 1 .. 7:
    if i != 6: b.addSubtree n
    else:
      node k, b, PragmasT, info:
        if isNew:
          leaf k, b, NoInlineT, info
        if n.kind == TagLit:
          var p = sub(n)
          while p.hasMore:
            if tag(k, p) notin without: b.addSubtree p
            skip p
    skip n

proc testable(k: var Keeper; r: Routine; owner: string; some: set[Tag]): seq[Cursor] =
  ## The clauses of these kinds. Those that cannot be tested are only noted.
  result = @[]
  for clause in clauses(k, r):
    if tag(k, clause) notin some: continue
    var names = Names(results: initHashSet[SymId](), answer: r.answer, resultName: "", olds: @[], raw: false)
    let problem = problemIn(k, propositionOf(k, clause, names))
    if problem.len == 0: result.add clause
    else: note k, "skipped", problem, owner, clause, @[]

proc namesFor(r: Routine; raw: bool): Names =
  Names(results: initHashSet[SymId](), answer: r.answer, resultName: Answer, olds: @[], raw: raw)

proc noEnsures(r: Routine): Ensured = Ensured(clauses: @[], names: @[], olds: @[], answer: r.answer, owner: "")

proc startEnsures(k: var Keeper; b: var TokenBuf; r: Routine; owner: string): Ensured =
  ## What has to be done at the start of the routine.
  result = Ensured(clauses: testable(k, r, owner, {EnsuresT}), names: @[], olds: @[], answer: r.answer, owner: owner)
  for clause in result.clauses:
    var one = namesFor(r, true)
    var shown: seq[Shown] = @[]
    addOldValues k, b, propositionOf(k, clause, one), one, shown
    result.names.add one
    result.olds.add shown

proc addEntry(k: var Keeper; b: var TokenBuf; decl: Cursor; symbol: string) =
  ## A proc with the parameters of an iterator that tests what the iterator requires.
  let r = routine(k, decl)
  let info = rawLineInfo(decl)
  let owner = shownName(symbol)
  let kept = k.locals
  k.locals = typesWith(k, r.params)
  k.list.add "tests" & Separator & symbol & "\n"
  node k, b, ProcT, info:
    b.define symbol, info
    dots b, 3
    b.addSubtree r.params
    dots b, 1
    node k, b, PragmasT, info:
      leaf k, b, NoInlineT, info
    dots b, 1
    node k, b, StmtsT, info:
      for clause in testable(k, r, owner, {RequiresT, AssumeT}):
        addTest k, b, clause, "requires", owner, namesFor(r, false), @[]
  k.locals = kept

proc nameOfType(k: Keeper; typ: Cursor): string =
  if typ.kind == Symbol: symName(typ, k.pool) else: ""

proc sameType(k: Keeper; a, b: Cursor): bool =
  if a.kind == Symbol or b.kind == Symbol: return a.kind == b.kind and symId(a, k.pool) == symId(b, k.pool)
  if tag(k, a) notin Scalars or tag(k, a) != tag(k, b): return false
  let x = sub(a)
  let y = sub(b)
  result = not x.hasMore or x.intVal == y.intVal

proc elementOf(k: Keeper; typ: Cursor): Cursor =
  ## Of a seq or an openArray.
  let name = nameOfType(k, typ)
  if not (name.startsWith("seq.0.") or name.startsWith("openArray.0.")): return default(Cursor)
  result = k.types.getOrDefault(symId(typ, k.pool), default(Cursor))
  if cursorIsNil(result): return
  result = sub(result)
  skip result
  skip result
  if tag(k, result) != AtT: return default(Cursor)
  result = sub(result)
  skip result

proc firstOfEnum(k: Keeper; typ: Cursor): string =
  result = ""
  if typ.kind != Symbol: return
  var n = k.types.getOrDefault(symId(typ, k.pool), default(Cursor))
  if cursorIsNil(n): return
  n = sub(n)
  for _ in 1 .. 4: skip n
  if tag(k, n) != EnumT: return
  n = sub(n)
  while n.hasMore:
    if tag(k, n) == EfldT: return symName(sub(n), k.pool)
    skip n

proc isCopied(k: Keeper; typ: Cursor): bool =
  ## An assignment can copy the value for sure.
  tag(k, typ) in Scalars or nameOfType(k, typ) == "string.0.sysvq0asl" or firstOfEnum(k, typ).len > 0

proc isListOfCopied(k: Keeper; typ: Cursor): bool =
  let element = elementOf(k, typ)
  nameOfType(k, typ).startsWith("seq.0.") and not cursorIsNil(element) and isCopied(k, element)

proc addZero(k: var Keeper; b: var TokenBuf; typ: Cursor; info: NifLineInfo) =
  ## The first value of the type.
  case tag(k, typ)
  of IntT: b.addIntLit 0
  of UIntT: b.addUIntLit 0
  of FloatT: b.addFloatLit 0.0
  of CharT: b.addCharLit '\0'
  of BoolT: leaf(k, b, FalseT, info)
  else:
    let name = firstOfEnum(k, typ)
    if name.len > 0: b.use name, info
    else: b.addStrLit ""

proc addField(k: var Keeper; b: var TokenBuf; list, field: string; info: NifLineInfo) =
  node k, b, DotT, info:
    b.use list, info
    b.use field, info
    b.addIntLit 0
    b.addStrLit "sysvq0asl"

type
  Change = object
    ## A wrong value for the result or a `var` parameter.
    what: string                   ## as the user reads it
    dest: string
    isVar: bool                    ## `dest` has the address of the value
    typ: Cursor
    value: TokenBuf
    list: string                   ## the value is the first element of this parameter if there is one, else ""

proc addChosen(k: var Keeper; symbol: string; info: NifLineInfo) =
  ## A proc that returns false.
  var b = createTokenBuf(32, k.pool, k.tags)
  node k, b, ProcT, info:
    b.define symbol, info
    dots b, 3
    leaf(k, b, ParamsT, info)
    leaf(k, b, BoolT, info)
    node k, b, PragmasT, info:
      leaf(k, b, NoInlineT, info)
    dots b, 1
    node k, b, StmtsT, info:
      node k, b, RetT, info: leaf(k, b, FalseT, info)
  k.late.addSubtree beginRead(b)

proc addChange(k: var Keeper; b: var TokenBuf; e: Ensured; c: var Change) =
  ## `if lengiChange(): (let x = VALUE; lengiDiffers(DEST, x); DEST = x)`. lengi makes the first proc true in the run that
  ## tries this change, and compares the values in the second.
  let info = rawLineInfo(e.clauses[0])
  let number = newName(k, "") & "." & k.module
  let chosen = ChangeName & number
  let differs = DiffersName & number
  let value = newName(k, "W")
  note k, "change", chosen, e.owner, e.clauses[0], @[c.what]
  let param = Shown(name: "", typ: c.typ, symbol: "", isVar: false)
  addLate k, differs, @[param, param], info
  addChosen k, chosen, info
  template dest() =
    if c.isVar: node(k, b, HderefT, info, b.use(c.dest, info))
    else: b.use c.dest, info
  template test() =
    node k, b, CallT, info: b.use chosen, info
  node k, b, IteT, info:
    if c.list.len == 0: test()
    else:
      node k, b, AndT, info:
        node k, b, LtT, info:
          node k, b, IntT, info: b.addIntLit 64
          b.addIntLit 0
          addField k, b, c.list, "len.0", info
        test()
    node k, b, ScopeT, info:
      node k, b, LetT, info:
        b.define value, info
        dots b, 2
        b.addSubtree c.typ
        b.addAll c.value
      node k, b, CallT, info:
        b.use differs, info
        dest()
        b.use value, info
      node k, b, AsgnT, info:
        dest()
        b.use value, info
    dots b, 1

proc newChange(k: Keeper; what: string; typ: Cursor): Change =
  Change(what: what, dest: Answer, isVar: false, typ: typ, value: createTokenBuf(16, k.pool, k.tags), list: "")

proc keepParams(k: var Keeper; b: var TokenBuf; r: Routine): seq[Kept] =
  ## The values of `var` parameters before the call.
  result = @[]
  if not k.weak or tag(k, r.params) != ParamsT: return
  let info = rawLineInfo(r.name)
  var p = sub(r.params)
  while p.hasMore:
    var typ = sub(p)
    for _ in 1 .. 3: skip typ
    if tag(k, typ) == MutT:
      let one = Kept(param: symName(sub(p), k.pool), variable: newName(k, "K"), typ: sub(typ))
      if isCopied(k, one.typ) or isListOfCopied(k, one.typ):
        node k, b, LetT, info:
          b.define one.variable, info
          dots b, 2
          b.addSubtree one.typ
          node(k, b, HderefT, info, b.use(one.param, info))
        result.add one
    skip p

proc addChanges(k: var Keeper; b: var TokenBuf; r: Routine; e: Ensured; kept: seq[Kept]) =
  ## Few for each proc: a first value, one less, the parameters of the same type, the first element of a list, and `var`
  ## parameters as they were.
  let info = rawLineInfo(r.name)
  let typ = r.answer
  for one in kept:
    var c = newChange(k, shownName(one.param) & " unchanged", one.typ)
    c.dest = one.param
    c.isVar = true
    c.value.use one.variable, info
    addChange k, b, e, c
  if typ.kind == DotToken or not (isCopied(k, typ) or isListOfCopied(k, typ)): return
  if isCopied(k, typ):
    let name = firstOfEnum(k, typ)
    var c = newChange(k, (case tag(k, typ)
                          of BoolT: "false"
                          of CharT: "'\\0'"
                          of IntT, UIntT, FloatT: "0"
                          else: (if name.len > 0: shownName(name) else: "\"\"")), typ)
    addZero k, c.value, typ, info
    addChange k, b, e, c
  if tag(k, typ) == BoolT:
    var c = newChange(k, "true", typ)
    leaf(k, c.value, TrueT, info)
    addChange k, b, e, c
  if tag(k, typ) in {IntT, UIntT}:
    var c = newChange(k, "one less", typ)
    node k, c.value, SubT, info:
      c.value.addSubtree typ
      c.value.use Answer, info
      if tag(k, typ) == IntT: c.value.addIntLit 1
      else: c.value.addUIntLit 1
    addChange k, b, e, c
  if tag(k, r.params) != ParamsT: return
  var p = sub(r.params)
  while p.hasMore:
    let name = symName(sub(p), k.pool)
    var own = sub(p)
    for _ in 1 .. 3: skip own
    let element = elementOf(k, own)
    if sameType(k, own, typ):
      var c = newChange(k, shownName(name), typ)
      c.value.use name, info
      addChange k, b, e, c
    elif not cursorIsNil(element) and sameType(k, element, typ):
      let isSeq = nameOfType(k, own).startsWith("seq.")
      var c = newChange(k, shownName(name) & "[0]", typ)
      c.list = name
      node k, c.value, PatT, info:
        addField k, c.value, name, (if isSeq: "data.0" else: "a.0"), info
        c.value.addIntLit 0
      addChange k, b, e, c
    skip p

proc addTesting(k: var Keeper; b: var TokenBuf; decl: Cursor; symbol, called: string) =
  ## The routine `symbol`, which tests the clauses of `decl` around a call of `called`.
  let r = routine(k, decl)
  let info = rawLineInfo(decl)
  let owner = shownName(symbol)
  k.list.add "tests" & Separator & symbol & "\n"
  let hasAnswer = r.answer.kind != DotToken
  let kept = k.locals
  k.locals = typesWith(k, r.params)
  b.openTag decl.cursorTagId
  b.appendLineInfo info
  addHeader k, b, decl, symbol, Clauses + ForC + {InlineT, NoInlineT, NoDestroyT}, true
  node k, b, StmtsT, info:
    if hasAnswer:
      node k, b, ResultT, info:
        b.define Answer, info
        dots b, 2
        b.addSubtree r.answer
        dots b, 1
    for clause in testable(k, r, owner, {RequiresT, AssumeT}):
      addTest k, b, clause, "requires", owner, namesFor(r, false), @[]
    let e = startEnsures(k, b, r, owner)
    let isTried = k.weak and e.clauses.len > 0 and r.body.kind != DotToken and not isLibrary(k, e.clauses[0])
    let before = if isTried: keepParams(k, b, r) else: @[]
    if hasAnswer:
      b.openTag TagId(uint32(ord(AsgnT) + 1))
      b.appendLineInfo info
      b.use Answer, info
    node k, b, CallT, info:
      b.use called, info
      if tag(k, r.params) == ParamsT:
        var p = sub(r.params)
        while p.hasMore:
          b.use symName(sub(p), k.pool), info
          skip p
    if hasAnswer: b.closeTag()
    if isTried: addChanges k, b, r, e, before
    for i in 0 ..< e.clauses.len: addTest k, b, e.clauses[i], "ensures", owner, e.names[i], e.olds[i]
    if hasAnswer:
      node k, b, RetT, info: b.use Answer, info
  b.closeTag()
  k.locals = kept

proc copyCode(k: var Keeper; b: var TokenBuf; n: Cursor)

proc copyYield(k: var Keeper; b: var TokenBuf; n: Cursor) =
  ## With the tests of the iterator in front.
  let y = k.yields
  let info = rawLineInfo(n)
  let value = sub(n)
  node k, b, StmtsT, info:
    var name = ""
    if value.kind == Symbol: name = symName(value, k.pool)
    else:
      name = newName(k, "Y")
      node k, b, LetT, info:
        b.define name, info
        dots b, 2
        b.addSubtree y.answer
        copyCode k, b, value
    for i in 0 ..< y.clauses.len:
      var one = y.names[i]
      one.resultName = name
      addTest k, b, y.clauses[i], "ensures", y.owner, one, y.olds[i]
    node k, b, YieldT, info: b.use name, info

proc addIterator(k: var Keeper; b: var TokenBuf; decl: Cursor; symbol: string) =
  ## The same iterator with tests in front of each `yield`.
  let r = routine(k, decl)
  let info = rawLineInfo(decl)
  let kept = k.locals
  let before = k.yields
  k.locals = typesWith(k, decl)
  b.openTag decl.cursorTagId
  b.appendLineInfo info
  addHeader k, b, decl, symbol, {}, false
  node k, b, StmtsT, info:
    k.yields = startEnsures(k, b, r, shownName(symbol))
    copyCode k, b, r.body
  b.closeTag()
  k.locals = kept
  k.yields = before

proc nameHere(k: var Keeper; symbol, what: string): string =
  ## A new name in this module. Two other modules may have the same one, so it gets a number.
  inc k.count
  result = derived(symbol, what & $k.count)
  result = result.substr(0, result.rfind('.')) & k.module

proc checkedName(k: var Keeper; head: Cursor): string =
  ## The routine that tests this call of the library, "" if the called one needs no test.
  result = ""
  if head.kind != Symbol: return
  let s = symId(head, k.pool)
  if k.checked.hasKey(s): return k.checked.getOrDefault(s, "")
  let decl = findRoutine(k, s)
  if not cursorIsNil(decl) and not isGeneric(k, decl):
    let r = routine(k, decl)
    let list = clauses(k, r)
    let symbol = symName(head, k.pool)
    let isForeign = symModule(k.pool, s) != k.module
    let isIterator = tag(k, decl) == IteratorT
    if list.len > 0 and isLibrary(k, list[0]) and not symbol.startsWith("=") and not (isIterator and isForeign) and
        not hasPragma(k, r, {MagicT, NoReturnT}):
      result = nameHere(k, symbol, "checked")
  k.checked[s] = result
  if result.len > 0:
    var b = createTokenBuf(256, k.pool, k.tags)
    if tag(k, decl) == IteratorT:
      let before = k.inLibrary
      k.inLibrary = true
      addIterator k, b, decl, result
      k.inLibrary = before
    else: addTesting k, b, decl, result, symName(head, k.pool)
    k.late.addSubtree beginRead(b)

proc entryName(k: var Keeper; head: Cursor): string =
  ## The proc that tests what an iterator requires, "" if that is nothing.
  result = ""
  if head.kind != Symbol: return
  let s = symId(head, k.pool)
  if k.entries.hasKey(s): return k.entries.getOrDefault(s, "")
  let decl = findRoutine(k, s)
  if not cursorIsNil(decl) and tag(k, decl) == IteratorT and not isGeneric(k, decl) and
      hasPragma(k, routine(k, decl), {RequiresT}):
    result = nameHere(k, symName(head, k.pool), "entry")
    var b = createTokenBuf(256, k.pool, k.tags)
    addEntry k, b, decl, result
    k.late.addSubtree beginRead(b)
  k.entries[s] = result

proc sameLine(a, b: NifLineInfo): bool = a.file == b.file and a.line == b.line and a.col == b.col

proc callsSomething(k: Keeper; n: Cursor): bool =
  result = false
  if n.kind != TagLit: return
  if tag(k, n) in Calls + Statements: return true
  var c = sub(n)
  while c.hasMore:
    if callsSomething(k, c): return true
    skip c

proc addEntryCall(k: var Keeper; b: var TokenBuf; call: Cursor; entry: string): seq[string] =
  ## In front of a loop. The result has a variable for each argument that must be computed only once.
  result = @[]
  let info = rawLineInfo(call)
  var c = sub(call)
  var params = sub(routine(k, findRoutine(k, symId(c, k.pool))).params)
  var args = createTokenBuf(64, k.pool, k.tags)
  skip c
  while c.hasMore:
    var name = ""
    if params.hasMore:
      if callsSomething(k, c):
        name = newName(k, "A")
        var typ = sub(params)
        for _ in 1 .. 3: skip typ
        if tag(k, typ) == SinkT: typ = sub(typ)
        node k, b, LetT, info:
          b.define name, info
          dots b, 2
          b.addSubtree typ
          copyCode k, b, c
      skip params
    result.add name
    if name.len > 0: args.use name, info
    else: args.addSubtree c
    skip c
  node k, b, CallT, info:
    b.use entry, info
    b.addAll args

proc copyLoopCall(k: var Keeper; b: var TokenBuf; call: Cursor; args: seq[string]) =
  if args.len == 0:
    copyCode k, b, call
    return
  let info = rawLineInfo(call)
  b.openTag call.cursorTagId
  b.appendLineInfo info
  var c = sub(call)
  let name = checkedName(k, c)
  if name.len > 0: b.use name, info
  else: b.addSubtree c
  skip c
  for arg in args:
    if arg.len > 0: b.use arg, info
    else: b.addSubtree c
    skip c
  b.closeTag()

proc copyLoop(k: var Keeper; b: var TokenBuf; n: Cursor) =
  ## `(for CALL VARIABLES (scope ..))`. The compiler has put the `ensures` of the iterator at the start of the body, with
  ## the position of the loop. The iterator tests it.
  let info = rawLineInfo(n)
  var c = sub(n)
  let entry = if tag(k, c) in Calls: entryName(k, sub(c)) else: ""
  var args: seq[string] = @[]
  if entry.len > 0:
    b.openTag TagId(uint32(ord(StmtsT) + 1))
    b.appendLineInfo info
    args = addEntryCall(k, b, c, entry)
  node k, b, ForT, info:
    copyLoopCall k, b, c, args
    skip c
    b.addSubtree c
    skip c
    while c.hasMore:
      if tag(k, c) != ScopeT: copyCode k, b, c
      else:
        node k, b, ScopeT, rawLineInfo(c):
          var s = sub(c)
          while s.hasMore and tag(k, s) == AssumeT and sameLine(rawLineInfo(s), info):
            b.addSubtree s
            skip s
          while s.hasMore:
            copyCode k, b, s
            skip s
      skip c
  if entry.len > 0: b.closeTag()

proc addStatement(k: var Keeper; b: var TokenBuf; n: Cursor) =
  ## `assume`, `assert` or `invariant`, with its test in front.
  let what = $tag(k, n)
  var names = Names(results: initHashSet[SymId](), answer: n, resultName: "", olds: @[], raw: false)
  let problem = if isLibrary(k, n): " " else: problemIn(k, propositionOf(k, n, names))
  if problem.len == 0: addTest k, b, n, what, "", names, @[]
  elif problem.len > 1: note k, "skipped", problem, "", n, @[]
  b.addSubtree n

proc addRoutine(k: var Keeper; b: var TokenBuf; n: Cursor) =
  let r = routine(k, n)
  let list = clauses(k, r)
  if isGeneric(k, n) or isLibrary(k, r.pragmas) and isLibrary(k, r.body):
    b.addSubtree n
    return
  let kept = k.locals
  let around = k.yields
  if r.name.kind != SymbolDef:       # anonymous, its own contracts are not tested
    k.locals = typesWith(k, n)
    k.yields = noEnsures(r)
    b.openTag n.cursorTagId
    b.appendLineInfo rawLineInfo(n)
    var c = sub(n)
    while c.hasMore:
      copyCode k, b, c
      skip c
    b.closeTag()
    k.locals = kept
    k.yields = around
    return
  k.locals = typesWith(k, n)
  k.yields = noEnsures(r)
  let symbol = symName(r.name, k.pool)
  if tag(k, n) == IteratorT and list.len > 0: addIterator k, b, n, symbol
  else:
    let split = isSplit(k, n)
    if split and tag(k, n) != FuncT:      # a method calls the version that it has
      b.openTag TagId(uint32(ord(ProcT) + 1))
    else: b.openTag n.cursorTagId
    b.appendLineInfo rawLineInfo(n)
    addHeader k, b, n, (if split: derived(symbol, "plain") else: symbol),
              (if split: Clauses + {ExportcT, BaseT} elif list.len > 0: Clauses + {InlineT, NoInlineT} else: {}),
              list.len > 0 and not split
    copyCode k, b, r.body
    b.closeTag()
    if split: addTesting k, b, n, symbol, derived(symbol, "plain")
  k.locals = kept
  k.yields = around

proc copyCode(k: var Keeper; b: var TokenBuf; n: Cursor) =
  ## Of the program.
  let t = tag(k, n)
  if n.kind != TagLit or t in {TypeT, TemplateT, MacroT, CommentT, PragmasT}: b.addSubtree n
  elif t == YieldT and k.yields.clauses.len > 0: copyYield k, b, n
  elif not k.inLibrary and t in Routines: addRoutine k, b, n
  elif not k.inLibrary and t in {AssumeT, AssertT, InvariantT}: addStatement k, b, n
  elif not k.inLibrary and t == ForT: copyLoop k, b, n
  else:
    b.openTag n.cursorTagId
    b.appendLineInfo rawLineInfo(n)
    var c = sub(n)
    if t in Calls and not k.inLibrary:
      let name = checkedName(k, c)
      if name.len > 0:
        b.use name, rawLineInfo(c)
        skip c
    while c.hasMore:
      copyCode k, b, c
      skip c
    b.closeTag()

proc newKeeper(folder, library, module: string): Keeper =
  let pool = newPool()
  let tags = createTags[Tag]()
  Keeper(weak: false, types: initTable[SymId, Cursor](), pool: pool, tags: tags,
         module: module, folder: folder, library: library, bufs: @[],
         own: Module(routines: initTable[SymId, Cursor]()), others: initTable[string, Module](),
         locals: initTable[SymId, Cursor](), globals: initTable[SymId, Cursor](),
         late: createTokenBuf(1000, pool, tags),
         yields: Ensured(clauses: @[], names: @[], olds: @[], answer: default(Cursor), owner: ""), inLibrary: false,
         checked: initTable[SymId, string](), entries: initTable[SymId, string](), list: "", count: 0)

proc withTests(folder, library, file, module: string; weak: bool; list: var string): string =
  ## The new content of the file.
  var k = newKeeper(folder, library, module)
  k.weak = weak
  let root = load(k, file)
  k.yields.answer = root
  var routines = initTable[SymId, Cursor]()
  collect k, root, routines
  k.own.routines = routines
  k.globals = typesWith(k, root)
  var d = sub(root)
  while d.hasMore:
    if tag(k, d) == TypeT: k.types[symId(sub(d), k.pool)] = d
    skip d
  var b = createTokenBuf(10000, k.pool, k.tags)
  b.openTag root.cursorTagId
  b.appendLineInfo rawLineInfo(root)
  var n = sub(root)
  while n.hasMore:
    copyCode k, b, n
    skip n
  b.addAll k.late
  b.closeTag()
  list = k.list
  result = toModuleString(b, "." & module)

proc libraryFolder(folder: string): string =
  ## Where the compiler keeps the modules of the standard library, from one of its files in the folder.
  const Option = "--stdcachedir\\3A"
  result = ""
  try:
    for kind, file in walkDir(path(folder)):
      let name = $file
      if kind != pcFile or not name.endsWith(".build.nif"): continue
      let text = readFile(name)
      let at = text.find(Option)
      if at >= 0: return text.substr(at + Option.len, text.find('"', at) - 1)
  except: discard

proc keepContracts*(folder, version: string; weak: bool; old: var seq[OldFile]): string =
  ## Changes the files `*.s.nif` and writes the lists of the contracts. Returns "" or the error message. `old`: the
  ## changed files as they were.
  ## Each list begins with the `version` of lengi. `weak` also adds the wrong results for `--weak-contracts`.
  old = @[]
  result = ""
  var files: seq[string] = @[]
  var modules = initHashSet[string]()
  let library = libraryFolder(folder)
  try:
    sources folder, files, modules
    for file in files:
      let before = readFile(file)
      if before.contains(BrokenName): continue       # it has the tests already
      let name = file.substr(0, file.len - ".s.nif".len - 1)
      var list = ""
      let after = withTests(folder, library, file, name.substr(name.rfind('/') + 1), weak, list)
      rewriteOrRaise name & ListEnding, version & "\n" & list
      if list.contains(BrokenName):
        rewriteOrRaise file, after
        old.add OldFile(name: file, content: before)
        old.add OldFile(name: name & ListEnding, content: version & "\n")
  except:
    discard restore(old)
    result = "cannot change the files of the compiler in " & folder
