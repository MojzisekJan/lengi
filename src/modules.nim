## Loading of the Leng modules and the table of module level symbols.
##
## A symbol that ends in `.` belongs to the module of its file. The other way round a module name does not mean module
## level: parameters of `main` and some labels and variables have one too, so look for a symbol among the locals
## first. No declaration is a cursor with `cursorIsNil`. Asking it for its kind crashes.
##
## The grammar is in `doc/internals/leng-spec.md` of the compiler, the last word on a construct has `src/lengc` there.
##
## Nine tenths of the text are procs, and most programs run few of those they contain. So a proc is only noted when its
## module is loaded and parsed by the first `findDecl`. All other declarations are parsed at once.

import std / [tables, dirs, paths, files, algorithm, strutils]
import "../compiler/src/lib" / [nifcoreparse, nifcdecl, nifreader, bif, stringviews]
import values, cheaders, cunit

export nifcoreparse, nifcdecl

type
  LazyProc = object
    module, offset: int32          ## where its text starts

  Chunk = object
    ## Parsed text: a proc, or the other declarations of a module.
    first, last: int               ## addresses of its tokens
    buf: int32

  PlacedField* = object
    bit*, width*: int              ## `width` is 0 if it is not a bit field

  PlacedObject* = object
    ## The layout of a struct of a C file, with the fields in the order of the declaration.
    size*, align*: int
    fields*: seq[PlacedField]

  CFunction* = object
    unit*: int                     ## from 1, number 0 is none
    name*: NameId

  ProgramObj = object
    pool*: Pool
    tags*: TagPool
    readers: seq[Reader]           ## of the modules, their files stay mapped
    roots: seq[NifLineInfo]        ## positions of the module nodes, those of the declarations are relative to them
    bufs: seq[TokenBuf]
    chunks: seq[Chunk]             ## by address
    decls: seq[Cursor]             ## by SymId, a nil cursor when there is none
    lazy: Table[SymId, LazyProc]   ## the procs that are not parsed yet
    enumBases: Table[SymId, Cursor]
    exports: Table[string, SymId]  ## C name of an `exportc` symbol
    init: seq[SymId]
    main: SymId
    hasNim*: bool                  ## C files made from Nim 2, where only the lines of the positions are right
    emits: seq[Cursor]             ## every `emit` outside of a proc
    emitProblem*: string           ## why the program cannot start with them, or ""
    dir*: string                   ## the folder with the Leng files
    cHeaders*: Table[string, bool]          ## those that were read for an inline function
    cVectors*: bool      ## a C file uses the functions of cvectors.nim
    answers*: Answers              ## of the C compiler about headers
    placed: Table[int, PlacedObject]        ## by `toUniqueId` of the body of the type
    cUnits*: seq[CUnit]            ## the C files of the program
    cBodies*: Table[SymId, CFunction]       ## the functions in them, whose body is not in the declaration
    cProblems*: seq[string]        ## why a C file could not be read
    files: seq[string]             ## by FileId, the real file name; "" when not computed yet
  Program* = ref ProgramObj        ## all modules, one shared pool

const
  NoSymId* = SymId(0)
  Suffix = ".c.nif"
  # the text of an `emit` that comes from ctoleng.nim
  CProblem* = "\1"                 ## something unsupported, the message follows
  CUnreachable* = "\2"             ## `__builtin_unreachable()`
  MaxDepth = 3000                  ## levels of one declaration, every level takes a part of the stack in all later steps
  NoEnd = -1                       ## results of `endOfTree`
  TooDeep = -2

proc newProgram*(): Program =
  Program(pool: newPool(), tags: createLengTagPool(), lazy: initTable[SymId, LazyProc](),
          enumBases: initTable[SymId, Cursor](), exports: initTable[string, SymId](), main: NoSymId,
          cHeaders: initTable[string, bool](), answers: initTable[string, Answer](),
          placed: initTable[int, PlacedObject](), cBodies: initTable[SymId, CFunction]())

proc hasDecl*(p: Program; s: SymId): bool =
  let i = int(uint32(s))
  result = i < p.decls.len and not cursorIsNil(p.decls[i]) or p.lazy.hasKey(s)

proc parseLazy(p: Program; s: SymId): Cursor

proc findDecl*(p: Program; s: SymId): Cursor =
  ## The whole declaration: `(proc`, `(gvar`, `(tvar`, `(const`, `(type`, or `(efld` for the name
  ## of an enum field. A nil cursor when there is none. Its `symKind` tells what it is.
  let i = int(uint32(s))
  result = if i < p.decls.len: p.decls[i] else: default(Cursor)
  if cursorIsNil(result): result = parseLazy(p, s)

proc enumBase*(p: Program; efld: SymId): Cursor =
  ## The base type of the enum an `efld` belongs to, nil when `efld` is something else.
  p.enumBases.getOrDefault(efld, default(Cursor))

proc mainProc*(p: Program): SymId = p.main
proc setMain*(p: Program; s: SymId) = p.main = s

proc initOrder*(p: Program): seq[SymId] =
  ## Globals and constants with an initial value, in the order they have to be set: constants, globals
  ## with a literal value, globals C sets in a constructor.
  p.init

proc moduleEmits*(p: Program): seq[Cursor] = p.emits

iterator loadedDecls*(p: Program): Cursor =
  ## All declarations except the procs.
  for i in 0 ..< p.decls.len:
    if not cursorIsNil(p.decls[i]) and p.decls[i].stmtKind != ProcS: yield p.decls[i]

proc hookSyms*(p: Program): seq[SymId] =
  ## The procs whose name starts with `=`.
  result = @[]
  for s in keys(uncheckedBorrow(p.lazy)):
    if p.pool.symString(s).startsWith("="): result.add s
  for i in 0 ..< p.decls.len:
    if not cursorIsNil(p.decls[i]) and p.decls[i].stmtKind == ProcS:
      if p.pool.symString(SymId(i)).startsWith("="): result.add SymId(i)

proc procSyms*(p: Program): seq[SymId] =
  ## The procs that are parsed, see `parseAll`.
  result = @[]
  for i in 0 ..< p.decls.len:
    if not cursorIsNil(p.decls[i]) and p.decls[i].stmtKind == ProcS: result.add SymId(i)

proc findExport*(p: Program; cname: string): SymId =
  ## The symbol a module exports under the C name, or `NoSymId`.
  p.exports.getOrDefault(cname, NoSymId)

proc findExportedProc*(p: Program; cname: string): SymId =
  ## A variable can have the name as well.
  result = findExport(p, cname)
  if result != NoSymId and findDecl(p, result).stmtKind != ProcS: result = NoSymId

const EnvName* = "ClE_0"     ## of the environment of a closure in the C code of Nim 2

proc symName*(p: Program; s: SymId): string =
  ## The name without number and module, for messages.
  result = p.pool.symBasename(s)
  if result.len == 0: result = p.pool.symString(s)
  # The compiler splits a proc with `requires` in two and names the parameters of the second part anew. `--contracts`
  # adds more parts.
  while true:
    let i = result.rfind('`')
    if i <= 0 or result.substr(i + 1).strip(leading = false, chars = {'0'..'9'}) notin
        ["b", "body", "plain", "checked", "entry"]: return
    result.setLen i

proc pragmasOf*(decl: Cursor): Cursor =
  ## The pragma slot of a declaration.
  result = sub(decl)
  skip result
  if decl.stmtKind == ProcS:
    skip result
    skip result

proc findPragma*(pragmas: Cursor; kind: LengPragma): Cursor =
  ## `(kind ...)` in a pragma slot, or a nil cursor.
  result = default(Cursor)
  if not cursorIsNil(pragmas) and pragmas.substructureKind == PragmasU:
    var p = sub(pragmas)
    while p.hasMore:
      if p.pragmaKind == kind: return p
      skip p

proc hasPragma*(pragmas: Cursor; kind: LengPragma): bool = not cursorIsNil(findPragma(pragmas, kind))

proc externOf(p: Program; s: SymId; pragma: Cursor): string =
  let arg = sub(pragma)
  if arg.hasMore and arg.kind == StrLit: strVal(arg, p.pool) else: p.pool.symBasename(s)

proc importName*(p: Program; s: SymId): string =
  ## The C name of an `importc` symbol, or "".
  result = ""
  if hasDecl(p, s):
    let d = findDecl(p, s)
    if d.symKind != EfldY:
      let imp = findPragma(pragmasOf(d), ImportcP)
      if not cursorIsNil(imp): result = externOf(p, s, imp)

proc internShortSymbols(p: Program; b: var TokenBuf) =
  ## The parser stores names of up to 3 bytes such as `x.0` inside the token, and `symId` would build and
  ## hash a string for them on every call. Replace them by references to the pool.
  for i in 0 ..< b.len:
    let k = b[i].kind
    if k == Symbol or k == SymbolDef:
      if (b[i].uoperand and StrInlineFlag) != 0'u32:
        let c = readonlyCursorAt(b, i)
        let id = symId(c, p.pool)
        b[i] = if k == Symbol: symToken(id) else: symdefToken(id)

proc sameText(a, b: Cursor): bool =
  toString(a, includeLineInfo = false) == toString(b, includeLineInfo = false)

proc sameParams(a, b: Cursor): bool =
  ## The same parameter types, the names may differ.
  if a.kind != TagLit or b.kind != TagLit: return a.kind == b.kind
  var x = sub(a)
  var y = sub(b)
  while x.hasMore and y.hasMore:
    if not sameText(takeParamDecl(x).typ, takeParamDecl(y).typ): return false
  result = x.hasMore == y.hasMore

proc sameCopy(a, b: Cursor): bool =
  ## Every module that uses an instantiated type has a copy of its declaration. The copies of a proc type
  ## may differ in the names of the parameters and in `(nimcall)`, which means nothing here.
  if a.stmtKind != TypeS or b.stmtKind != TypeS: return false
  var x = asTypeDecl(a).body
  var y = asTypeDecl(b).body
  if x.typeKind == ProctypeT and y.typeKind == ProctypeT:
    let v = takeProcType(x)
    let w = takeProcType(y)
    result = sameParams(v.params, w.params) and sameText(v.returnType, w.returnType)
  else:
    result = sameText(a, b)

proc setDecl*(p: Program; s: SymId; decl: Cursor) =
  let i = int(uint32(s))
  while p.decls.len <= i: p.decls.add default(Cursor)
  p.decls[i] = decl

proc setExport*(p: Program; name: string; s: SymId) =
  ## The first one counts, the program may have an own version of a function of the library.
  if not p.exports.hasKey(name): p.exports[name] = s

proc setCBody*(p: Program; s: SymId; unit: int; name: NameId) =
  p.cBodies[s] = CFunction(unit: unit, name: name)

proc setPlaced*(p: Program; typ: SymId; o: PlacedObject) =
  ## The type is declared already.
  p.placed[asTypeDecl(findDecl(p, typ)).body.toUniqueId] = o

proc findPlaced*(p: Program; body: Cursor; dest: var PlacedObject): bool =
  result = p.placed.len > 0 and p.placed.hasKey(body.toUniqueId)
  if result: dest = p.placed.getOrDefault(body.toUniqueId, dest)

proc register(p: Program; s: SymId; decl: Cursor): string =
  if hasDecl(p, s):
    return if sameCopy(findDecl(p, s), decl): "" else: "declared twice: " & p.pool.symString(s)
  setDecl p, s, decl
  result = ""

proc registerEnumFields(p: Program; typeDecl: Cursor): string =
  result = ""
  let body = asTypeDecl(typeDecl).body
  if body.typeKind == EnumT:
    var f = sub(body)
    let base = f
    skip f
    while f.hasMore:
      if f.substructureKind == EfldU:
        let s = symId(sub(f), p.pool)
        result = register(p, s, f)
        if result.len > 0: return
        p.enumBases[s] = base
      skip f

proc registerExport(p: Program; s: SymId; decl: Cursor) =
  let e = findPragma(pragmasOf(decl), ExportcP)
  if not cursorIsNil(e):
    let name = externOf(p, s, e)
    p.exports[name] = s
    if name == "main" and decl.stmtKind == ProcS: p.main = s

proc registerToplevel(p: Program; list: Cursor): string =
  result = ""
  var n = sub(list)
  while n.hasMore:
    case n.stmtKind
    of StmtsS:
      result = registerToplevel(p, n)
    of ProcS, GvarS, TvarS, VarS, ConstS, TypeS:
      let s = symId(sub(n), p.pool)
      result = register(p, s, n)
      if result.len == 0:
        if n.stmtKind == TypeS: result = registerEnumFields(p, n)
        else: registerExport(p, s, n)
    of EmitS:
      p.emits.add n
    else:
      if n.kind != DotToken:
        result = "unsupported at module level: " & toString(n, includeLineInfo = false)
    if result.len > 0: return
    skip n

proc addChunk*(p: Program; b: sink TokenBuf): Cursor =
  ## Keeps the buffer and returns its first node.
  internShortSymbols p, b
  result = beginRead(b)
  let first = result.toUniqueId
  p.chunks.add Chunk(first: first, last: first + b.len * sizeof(NifToken), buf: int32(p.bufs.len))
  var i = p.chunks.len - 1
  while i > 0 and p.chunks[i-1].first > first:
    swap p.chunks[i-1], p.chunks[i]
    dec i
  p.bufs.add ensureMove(b)

proc parseLazy(p: Program; s: SymId): Cursor =
  ## The declaration of a proc that nobody has asked for yet, a nil cursor for any other symbol.
  let at = p.lazy.getOrDefault(s, LazyProc(module: -1'i32, offset: 0'i32))
  if at.module < 0'i32: return default(Cursor)
  p.lazy.del s
  let m = int(at.module)
  var b = createTokenBuf(256, p.pool, p.tags)
  jumpTo p.readers[m], int(at.offset)
  parse p.readers[m], b, p.roots[m]
  result = addChunk(p, ensureMove(b))
  setDecl p, s, result

proc fileText(r: var Reader): StringView =
  ## The mapped file, empty when it does not start with a NIF directive.
  jumpTo r, 0
  let isNif = startsWith(r, "(.nif")
  var t = default(ExpandedToken)
  next r, t
  result = StringView(p: t.data.p, len: 0)
  if isNif:      # the name of the directive begins behind the parenthesis
    result.p = cast[pchar](cast[int](t.data.p) - 1)
    result.len = fileSize(r)

proc skipDirectives(r: var Reader) =
  ## Goes to the module node.
  jumpTo r, 0
  var t = default(ExpandedToken)
  var start = 0
  next r, t
  while t.tk == ParLe and startsWith(t.data, "."):
    while t.tk != ParRi and t.tk != EofToken: next r, t
    start = offset(r)
    next r, t
  jumpTo r, start

proc isAt(text: StringView; i: int; word: string): bool =
  result = i + word.len <= text.len
  for k in 0 ..< word.len:
    if not result or text[i+k] != word[k]: return false

proc parseAll*(p: Program) =
  ## For a program that runs in several processes, so that they do not all parse the same procs.
  let procs = p.lazy
  for s in keys(procs): discard parseLazy(p, s)

proc endOfTree(text: StringView; start: int; isExported: var bool): int =
  ## The place behind the `)` that closes the tree `start` is in, or `NoEnd` or `TooDeep`. NIF escapes quotes and
  ## parentheses in names and strings, so a string or a comment ends at the next `"` or `#`.
  isExported = false
  var depth = 1
  var i = start
  while i < text.len:
    let c = text[i]
    if c > ')': discard      # most characters. All that matter are at most `)`
    elif c == '(':
      inc depth
      if depth > MaxDepth: return TooDeep
      if isAt(text, i + 1, "exportc"): isExported = true
    elif c == ')':
      dec depth
      if depth == 0: return i + 1
    elif c == '"' or c == '#' or c == '\'':
      inc i
      while i < text.len and text[i] != c: inc i
    inc i
  result = NoEnd

proc treeProblem(stop: int): string =
  if stop == TooDeep: "a declaration has more than " & $MaxDepth & " nested levels" else: "unexpected end of the file"

proc noteProc(p: Program; r: var Reader; text: StringView; start: int; isExported: var bool): string =
  ## Enters the proc whose `(proc` was just read into the table, and goes on behind it.
  splitSymbols r, false
  var name = default(ExpandedToken)
  next r, name
  if name.tk != SymbolDef: return "a proc without a name"
  let s = symId(p.pool, decodeStr(r, name))
  if hasDecl(p, s): return "declared twice: " & p.pool.symString(s)
  let stop = endOfTree(text, offset(r), isExported)
  if stop < 0 or stop >= text.len: return treeProblem(stop)
  jumpTo r, stop
  if not isExported: p.lazy[s] = LazyProc(module: int32(p.readers.len), offset: int32(start))
  result = ""

proc parseDecls(p: Program; r: var Reader; text: StringView; root: NifLineInfo; b: var TokenBuf): string =
  ## Reads the children of the module node. `b` gets those that are needed at once: all but the procs, and the exported
  ## procs, because their pragmas are.
  result = ""
  var t = default(ExpandedToken)
  while result.len == 0:
    let start = offset(r)
    next r, t
    if t.tk == ParRi: return
    if t.tk == EofToken: return "unexpected end of the file"
    var isNeeded = true
    if t.tk == ParLe and t.data == "proc": result = noteProc(p, r, text, start, isNeeded)
    elif t.tk == ParLe:
      var isExported = false
      let stop = endOfTree(text, offset(r), isExported)
      if stop < 0: result = treeProblem(stop)
    if isNeeded and result.len == 0:
      jumpTo r, start
      parse r, b, root

proc loadModule(p: Program; file: string): string =
  if isBifFile(file): return "binary NIF is not supported: " & file
  var r = nifreader.open(file)
  let text = fileText(r)
  if text.len == 0: return "not a NIF file: " & file
  skipDirectives r
  let root = peekRootInfo(r, p.pool)
  var t = default(ExpandedToken)
  next r, t
  if t.tk != ParLe or t.data != "stmts": return "expected (stmts at the start of " & file
  var b = createTokenBuf(1024, p.pool, p.tags)
  b.openTag p.tags.registerTag("stmts")
  if root.isValid: b.appendLineInfo root
  result = parseDecls(p, r, text, root, b)
  if result.len == 0:
    b.closeTag()
    p.readers.add ensureMove(r)
    p.roots.add root
    result = registerToplevel(p, addChunk(p, ensureMove(b)))
  if result.len > 0: result = file & ": " & result

proc parseSource*(p: Program; file: string): Cursor =
  ## The tree of a checked module, a file `*.s.nif`. A nil cursor if it cannot be read.
  var r = nifreader.open(file)
  let text = fileText(r)
  skipDirectives r
  let start = offset(r)
  var isExported = false
  var t = default(ExpandedToken)
  next r, t
  if text.len == 0 or t.tk != ParLe or endOfTree(text, offset(r), isExported) < 0: return default(Cursor)
  jumpTo r, start
  var b = createTokenBuf(1024, p.pool, p.tags)
  parse r, b, default(NifLineInfo)
  result = addChunk(p, ensureMove(b))

proc isLiteral(n: Cursor): bool =
  ## `isLiteral` of codegen.nim: the values C puts into the initializer of the global itself.
  case n.kind
  of IntLit, UIntLit, FloatLit, CharLit, StrLit, DotToken: result = true
  of TagLit:
    case n.exprKind
    of FalseC, TrueC, InfC, NeginfC, NanC, SufC, NilC: result = true
    of AconstrC, OconstrC, CastC, ConvC:
      result = true
      var x = sub(n)
      skip x
      while x.hasMore:
        var v = x
        if x.substructureKind == KvU:
          v = sub(x)
          skip v
        if not isLiteral(v): return false
        skip x
    else: result = false
  else: result = false

proc collectInit(p: Program) =
  var literals: seq[SymId] = @[]
  var others: seq[SymId] = @[]
  for i in 0 ..< p.bufs.len:   # only the declarations of the modules, no proc is asked for before
    var n = sub(readonlyCursorAt(p.bufs[i], 0))
    while n.hasMore:
      if n.stmtKind in {GvarS, TvarS, VarS, ConstS}:
        var c = n
        let d = takeVarDecl(c)
        let s = symId(d.name, p.pool)
        if d.value.kind == DotToken: discard
        elif n.stmtKind == ConstS: p.init.add s
        elif isLiteral(d.value): literals.add s
        else: others.add s
      skip n
  for s in literals: p.init.add s
  for s in others: p.init.add s

proc moduleFiles*(dir: string; files: var seq[string]): string =
  ## In the order of their names. Returns "" or the error message.
  result = ""
  try:
    for kind, path in walkDir(path(dir), checkDir = true):
      let f = $path
      if kind != pcDir and f.endsWith(Suffix): files.add f
  except:
    return "cannot read the folder " & dir
  if files.len == 0:
    result = "no *" & Suffix & " files in " & dir & ", the compiler writes them to " &
      "NIMCACHE/c/NAME, a folder for each program"
  sort files

proc loadProgram*(p: Program; dir: string): string =
  ## Loads all `*.c.nif` files of the folder into a new program. Returns "" or the error message.
  var files: seq[string] = @[]
  result = moduleFiles(dir, files)
  if result.len > 0: return
  for f in files:
    result = if fileExists(path(f)): loadModule(p, f) else: f & " is no plain file"     # a pipe could have no end
    if result.len > 0: return
  collectInit p
  if p.main == NoSymId: result = "no proc with (exportc \"main\") in " & dir

proc chunkOf(p: Program; c: Cursor): int =
  ## The index of the chunk that contains the node, -1 for a node made by the interpreter.
  let at = c.toUniqueId
  var lo = 0
  var hi = p.chunks.len
  while lo < hi:
    let mid = (lo + hi) div 2
    if p.chunks[mid].last <= at: lo = mid + 1
    else: hi = mid
  result = if lo < p.chunks.len and p.chunks[lo].first <= at: lo else: -1

proc infoBefore(b: TokenBuf; c: Cursor): NifLineInfo =
  ## The parser writes a position only where it differs from that of the previous token.
  var i = cursorToPosition(b, c)
  while i > 0:
    dec i
    if b[i].kind == LineInfoLit:
      dec i
      while b[i].kind == ExtendedSuffix: dec i
      return rawLineInfo(readonlyCursorAt(b, i))
  result = NoNifLineInfo

proc fileName*(p: Program; f: FileId): string =
  let i = int(f)
  while p.files.len <= i: p.files.add ""
  if p.files[i].len == 0: p.files[i] = realFile(p.pool.filenames[f])
  result = p.files[i]

proc hasFile*(p: Program; ending: string): bool =
  ## Whether the program has code from a file whose path ends like this.
  for i in 1 .. p.pool.filenames.len:
    if p.pool.filenames[FileId(i)].endsWith(ending): return true
  result = false

proc posOf*(p: Program; c: Cursor): SrcPos =
  ## The source position of a node, columns counted from 1 as in the messages of the compiler.
  ## An empty file name for a node made by the interpreter.
  result = noPos()
  let k = chunkOf(p, c)
  if k < 0: return
  var info = rawLineInfo(c)
  if not info.isValid: info = infoBefore(p.bufs[int(p.chunks[k].buf)], c)
  if info.isValid:
    result = SrcPos(file: fileName(p, info.file), line: info.line, col: info.col + 1'i32)
    if p.hasNim and result.file.endsWith(".nim"): result.col = 0'i32
