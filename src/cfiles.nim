## The C files that a program brings along with `{.compile: "helper.c".}`. The build file of the compiler names them and
## the options for the C compiler. That one runs the preprocessor, the rest is done here: a file is read when the
## program is loaded, a function is translated to Leng when it is called first.

import std / [tables, strutils, files, paths, syncio, os]
import "../compiler/src/lib" / nifcore
import values, ctokens, cunit, cparse, ctoleng, clibrary, cvectors, modules, cheaders, cextras

const
  # The headers of the C library declare functions with a special meaning for an optimised or a checked build, and
  # GCC has headers with vector instructions that a program asks for by these macros.
  Undefined = ["__OPTIMIZE__", "__SIZEOF_INT128__", "__MMX__", "__SSE__", "__SSE2__", "__SSE3__",
               "__SSSE3__", "__SSE4_1__", "__SSE4_2__", "__AVX__", "__AVX2__", "__AVX512F__", "__BMI__", "__BMI2__",
               "__ARM_NEON", "__ARM_NEON__"]

  # these libraries look only at the processor: stb_image, stb_image_resize, SQLite
  Plain = ["STBI_NO_SIMD", "STBIR_NO_SIMD", "SQLITE_DISABLE_INTRINSIC"]
  ProgramMark* = "(cprogram)"      ## in the build file of a program whose `main` is in a C file

type
  CSource = object
    path, options: string

proc behind(s, mark: string): string =
  let i = s.find(mark)
  if i < 0: "" else: s.substr(i + mark.len)

proc upTo(s: string; stop: char): string =
  let i = s.find(stop)
  if i < 0: s else: s.substr(0, i - 1)

proc nextStep(build: string; start: int): int =
  ## The next `(do cc`, or -1. Every program has a build file, so this looks at each character only once.
  for i in start ..< build.len - 6:
    if build[i] == '(' and build[i + 1] == 'd' and build[i + 4] == 'c' and build[i + 5] == 'c': return i
  result = -1

proc inputOf(build: string; step: int): string =
  ## The first string behind `(do cc (input`.
  var first = step
  while first < build.len and build[first] != '"': inc first
  inc first
  var last = first
  while last < build.len and build[last] != '"': inc last
  result = unescaped(build.substr(first, last - 1))

proc inputs(build, folder: string; root: var string): seq[CSource] =
  ## The `(do cc ...)` of the build file, without those for the C files that the compiler of Nimony made in `folder`. `root`
  ## becomes the folder in which it was called, "" if the build file does not tell.
  result = @[]
  let own = folder.substr(folder.rfind('/') + 1) & "/"
  let hasOwn = not build.contains(ProgramMark)
  var next = nextStep(build, 0)
  while next >= 0:
    let start = next
    next = nextStep(build, start + 1)
    let path = inputOf(build, start)
    if path.len == 0: continue
    let at = path.rfind(own)
    let isOwn = hasOwn and at >= 0 and path.rfind('/') == at + own.len - 1
    if isOwn and not path.startsWith("/") and folder.endsWith("/" & path.substr(0, at + own.len - 2)):
      root = folder.substr(0, folder.len - 1 - (at + own.len))
    if isOwn or not path.endsWith(".c") or path.endsWith("/vendor/mimalloc/src/static.c"): continue
    var options = ""
    let step = if next < 0: build.substr(start) else: build.substr(start, next - 1)
    for part in quotedParts(step.behind("(args").upTo(')')):
      if part != "-MD": options.add " " & quoteShell(part)
    result.add CSource(path: path, options: options)

proc callFolder(folder, source: string): string =
  ## Where the compiler was called. The build file does not tell it if the folder for the Leng files was given with its
  ## whole path, so this looks for the first C file from there upwards.
  result = ""
  var at = folder
  while true:
    let slash = at.rfind('/')
    if slash <= 0: return
    at = at.substr(0, slash - 1)
    if fileExists(at & "/" & source): return at

proc preprocessed(source: CSource; command, root, temporary: string; problem: var string): string =
  # With `__BLOCKS__` the headers of macOS have declarations with `^`.
  var line = "LC_ALL=C " & command & source.options & " -E -O0 -U__BLOCKS__ -D__NO_CTYPE -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0"   # macOS checks if it is not defined
  for m in Undefined: line.add " -U" & m
  for m in Plain: line.add " -D" & m
  line.add " -o " & quoteShell(temporary & ".i") & " " & quoteShell(source.path) & " > " &
    quoteShell(temporary & ".log") & " 2>&1"
  if root.len > 0: line = "cd " & quoteShell(root) & " && " & line
  result = ""
  if execShellCmd(line) != 0:
    let log = try: readFile(temporary & ".log") except: ""
    problem = "the C compiler cannot read " & (if temporary & ".c" == source.path: "it" else: source.path)
    for message in splitLines(log):
      let e = message.find("error: ")
      if e >= 0:
        problem.add ": " & message.substr(e + len("error: "))
        break
  else:
    result = try: readFile(temporary & ".i") except: ""
    if result.len == 0: problem = "the output of the C compiler for " & source.path & " is empty"
  for ending in [".i", ".log"]: discard tryRemoveFile(path(temporary & ending))

proc addUnit(p: Program; name, text, root: string; isShared = false): CUnit {.discardable.} =
  let u = newUnit(name, p.cUnits.len + 1, p.pool)
  result = u
  u.root = root
  u.isShared = isShared
  readTokens u.w, text
  if text.contains("__builtin_ia32_"): p.cVectors = true
  if u.w.problem.len > 0:
    p.cProblems.add name & " has " & u.w.problem
    return
  p.cUnits.add u
  readUnit u
  if u.failed: p.cProblems.add name & " has " & u.problem
  declareUnit p, u

proc addOnce(p: Program; part, text: string) =
  if p.cHeaders.hasKey(part): return
  p.cHeaders[part] = true
  addUnit p, LibraryName, "# 1 \"" & LibraryName & "\"\n" & text, ""

proc addLibrary(p: Program) =
  ## A program without C code gets it when it calls the first function of it.
  if p.cUnits.len > 0:
    addOnce p, "clibrary", LibraryText
    if p.cVectors: addOnce p, "vectors", vectorLibrary()

proc ownFunction*(p: Program; name: string): SymId =
  ## A function of `clibrary.nim` or `cextras.nim`, or a variable of the second one, `NoSymId` for any other name.
  const Prefix = "__isoc99_"       # the `scanf` of glibc before C23
  let name = if name.startsWith(Prefix): name.substr(Prefix.len) else: name
  if name in ExtraFunctions or name in ExtraVariables: addOnce p, "cextras", ExtraText
  elif name in LibraryFunctions: addOnce p, "clibrary", LibraryText
  else: return NoSymId
  result = findExport(p, name)

proc addText(p: Program; name, text: string; unit: var nil CUnit): string =
  ## A C file that the program has not as a file. The result is the problem with it, or "".
  let dir = p.dir
  let temporary = writableName(dir)
  var root = ""
  discard inputs(buildFile(dir), dir.strip(leading = false, chars = {'/'}), root)
  result = ""
  try: writeFile temporary & ".c", "#define _GNU_SOURCE\n#include <stddef.h>\n#include <math.h>\n" & text
  except: return "cannot write " & temporary & ".c"
  let whole = try: $absolutePath(path(temporary)) except: temporary     # the compiler runs in another folder
  let source = CSource(path: whole & ".c", options: "")
  let c = preprocessed(source, compilerCommand(dir), root, whole, result)
  removeFiles temporary
  if result.len == 0: unit = addUnit(p, name, c, root, true)

const
  NimProc = "lengi_nim_"       ## stands in the C code for a proc of Nim, the number of the proc follows
  # These attributes change the machine code or the messages of the C compiler, and not what a proc does.
  QuietAttributes = ["target", "noinline", "always_inline", "cold", "hot", "flatten", "used", "unused", "optimize",
                     "nothrow", "leaf", "noclone", "no_icf", "externally_visible", "deprecated", "visibility",
                     "warn_unused_result", "no_instrument_function", "no_sanitize", "no_sanitize_address",
                     "no_sanitize_thread", "no_sanitize_undefined", "no_stack_protector", "no_split_stack"]

proc emittedName(p: Program; x: Cursor; procs: var seq[SymId]; includes, problem: var string): string =
  ## What the C compiler writes for a name of Nim in an `emit` outside of the procs. A name with `importc` or `exportc`
  ## is its C name. Any other proc gets a name of its own here, see `procProblem`.
  result = ""
  if x.kind != Symbol:
    problem = " with a value that is no text and no name"
    return
  let s = symId(x, p.pool)
  let d = if hasDecl(p, s): findDecl(p, s) else: default(Cursor)
  if cursorIsNil(d) or d.stmtKind notin {ProcS, GvarS, TvarS, VarS, ConstS}:
    problem = " with the name " & symName(p, s) & ", which is no proc and no variable"
    return
  result = importName(p, s)
  if result.len > 0:
    let header = findPragma(pragmasOf(d), HeaderP)
    if not cursorIsNil(header):
      let line = includeLine(strVal(sub(header), p.pool)) & "\n"
      if not includes.contains(line): includes.add line
    return
  let exported = findPragma(pragmasOf(d), ExportcP)
  if not cursorIsNil(exported):
    let arg = sub(exported)
    result = if arg.hasMore and arg.kind == StrLit: strVal(arg, p.pool) else: p.pool.symBasename(s)
  elif d.stmtKind == ProcS:
    var at = procs.find(s)
    if at < 0:
      at = procs.len
      procs.add s
    result = NimProc & $at
  else: problem = " with the variable " & symName(p, s) & " of Nim, which has no `exportc`"

proc isNimProc(u: CUnit; i: int): bool =
  i >= 0 and i < u.w.tokens.len and u.w.tokens[i].kind == NameToken and u.text(u.w.tokens[i].word).startsWith(NimProc)

proc wordAt(u: CUnit; i: int): Word =
  if i >= 0 and i < u.w.tokens.len: knownWord(u.w.tokens[i]) else: NoWord

proc quietAttributes(u: CUnit; start: int; problem: var string): int =
  ## The token behind the `__attribute__((...))` that begin at `start`, -1 if they are not written as expected.
  ## `problem` names an attribute that could change what the proc does.
  var k = start
  while wordAt(u, k) == AttributeW:
    if wordAt(u, k + 1) != LParen or wordAt(u, k + 2) != LParen: return -1
    k += 3
    while wordAt(u, k) != RParen:
      if wordAt(u, k) == Comma:
        inc k
        continue
      if k >= u.w.tokens.len or u.w.tokens[k].kind != NameToken: return -1
      var name = u.text(u.w.tokens[k].word)
      if name.len > 4 and name.startsWith("__") and name.endsWith("__"): name = name.substr(2, name.len - 3)
      if name notin QuietAttributes:
        problem = " with the attribute " & name & " for a proc of Nim"
        return -1
      inc k
      if wordAt(u, k) == LParen:
        var depth = 0
        while k < u.w.tokens.len:
          if wordAt(u, k) == LParen: inc depth
          elif wordAt(u, k) == RParen:
            dec depth
            if depth == 0: break
          inc k
        inc k
    if wordAt(u, k + 1) != RParen: return -1
    k += 2
  result = k

proc procProblem(p: Program; u: CUnit; procs: seq[SymId]; at: var int): string =
  ## A proc of Nim has no declaration that the C reader could use, so the C code may only name it in
  ## `extern __typeof__(f) f __attribute__((...));`, which gives the proc attributes for the C compiler. The result
  ## is "" if that is so, `at` becomes the token of the problem.
  result = ""
  var i = 0
  while i < u.w.tokens.len:
    if not isNimProc(u, i):
      inc i
      continue
    at = i
    let isOwn = wordAt(u, i - 1) == VoidW and wordAt(u, i + 1) == LParen and wordAt(u, i + 2) == RParen and
                wordAt(u, i + 3) == Semicolon and wordAt(u, i - 2) in {NoWord, Semicolon}
    var next = -1
    if isOwn: next = i + 4
    elif wordAt(u, i - 3) == ExternW and wordAt(u, i - 2) == TypeofW and wordAt(u, i - 1) == LParen and
        wordAt(u, i + 1) == RParen and isNimProc(u, i + 2) and u.w.tokens[i + 2].word == u.w.tokens[i].word and
        wordAt(u, i - 4) in {Semicolon, RBrace}:
      next = quietAttributes(u, i + 3, result)
      if next >= 0 and wordAt(u, next) != Semicolon: next = -1
      if next >= 0: inc next
    if next < 0:
      if result.len == 0:
        var number = 0
        for c in u.text(u.w.tokens[i].word).substr(NimProc.len):
          number = if c in {'0'..'9'} and number < procs.len: number * 10 + (ord(c) - ord('0')) else: procs.len
        let name = if number < procs.len: symName(p, procs[number]) else: "?"
        result = " that uses the proc " & name & " of Nim for more than attributes"
      return
    i = next

proc emitWith(p: Program; u: CUnit; token: int): int =
  ## The `emit` that the token is from, the first one if no line fits.
  result = 0
  if token < 0 or token >= u.w.tokens.len: return
  let t = u.w.tokens[token]
  let all = moduleEmits(p)
  for i in 0 ..< all.len:
    let pos = posOf(p, all[i])
    if int(pos.line) == int(t.line) and int(t.file) < u.w.files.len and pos.file == u.w.files[int(t.file)]: return i

proc loadEmits(p: Program) =
  ## `emit` outside of the procs, as one C file. The program does not start if a part of it cannot be read.
  var text, includes = ""
  var procs: seq[SymId] = @[]
  let all = moduleEmits(p)
  for i in 0 ..< all.len:
    let pos = posOf(p, all[i])
    text.add "\n# " & $max(pos.line, 1) & " \"" & pos.file & "\"\n"
    var x = sub(all[i])
    while x.hasMore:
      if x.kind == StrLit: text.add strVal(x, p.pool)
      else:
        var problem = ""
        text.add emittedName(p, x, procs, includes, problem)
        if problem.len > 0:
          p.emitProblem = problem
          p.emitProblemAt = i
          return
      skip x
  var declared = ""
  for i in 0 ..< procs.len: declared.add "void " & NimProc & $i & "();\n"
  var unit: nil CUnit = nil
  let problem = addText(p, "an emit", includes & declared & text, unit)
  if problem.len > 0: p.emitProblem = " (" & problem & ")"
  elif unit != nil:
    var token = -1
    if unit.w.problem.len > 0: p.emitProblem = " with " & unit.w.problem
    elif procs.len > 0:
      let found = procProblem(p, unit, procs, token)
      p.emitProblem = found
    for i in 0 ..< unit.lost.len:
      # what a header of the system declares is no problem until the code uses it
      if p.emitProblem.len == 0 and not unit.w.inSystem[int(unit.w.tokens[unit.lost[i].first].file)]:
        p.emitProblem = " with " & unit.lost[i].problem
        token = unit.lost[i].token
    p.emitProblemAt = emitWith(p, unit, token)

proc leavesEmit(w: Words): string =
  ## Why the code of an emit in a proc cannot be a function of its own, or "". The reader finds a `break` or a `goto`
  ## that leads out of it.
  result = ""
  var depth = 0
  var last = w.tokens.len - 1
  while last >= 0 and w.tokens[last].kind == EndToken: dec last
  for i in 0 .. last:
    let word = knownWord(w.tokens[i])
    if word == LBrace: inc depth
    elif word == RBrace:
      dec depth
      if depth == 0 and i < last: return "braces that close outside of it"
    elif word == ReturnW: return "a return"
  if depth != 0: result = "braces that close outside of it"

proc emitFunction*(p: Program; params, body: string; procNames: seq[string]; problem: var string): SymId =
  ## The C code of an emit in a proc, as a function with these parameters. Without one `problem` says why.
  ## `procNames` are the variables of the proc, for the message about code that uses one by its name.
  let name = "lengi_emit_" & $p.cUnits.len
  let u = newUnit("an emit", p.cUnits.len + 1, p.pool)
  u.isShared = true
  u.procNames = procNames
  readTokens u.w, "# 1 \"an emit\"\nstatic void " & name & "(" & params & ") {" & body & "\n}\n"
  problem = u.w.problem
  if problem.len == 0: problem = leavesEmit(u.w)
  if problem.len == 0:
    readUnit u
    if u.failed: problem = u.problem
    elif u.lost.len > 0: problem = u.lost[0].problem
  if problem.len > 0: return NoSymId
  p.cUnits.add u
  declareUnit p, u
  addLibrary p
  result = findExport(p, name)
  if result == NoSymId: problem = "code that lengi cannot read"

proc headerFunction*(p: Program; name, header: string): SymId =
  ## An inline function of a header, or `NoSymId`. The header is read when the first function of it is missing.
  if not p.cHeaders.hasKey(header):
    p.cHeaders[header] = true
    var unit: nil CUnit = nil
    let problem = addText(p, "a header", includeLine(header) & "\n", unit)
    if problem.len > 0: p.cProblems.add problem
    addLibrary p
  result = findExport(p, name)
  if result != NoSymId and not p.cBodies.hasKey(result): result = NoSymId

proc insertInto(text: var string; name, first: string) =
  ## Puts code at the begin of the body of a function of Nim. NAME stands for its last parameter.
  const Letters = {'a'..'z', 'A'..'Z', '0'..'9', '_'}
  var at = text.find(name)
  while at >= 0:
    let close = text.find(')', at)
    if close < 0: return
    if (at == 0 or text[at-1] notin Letters) and close + 2 < text.len and text[close+1] == ' ' and text[close+2] == '{':
      var start = close
      while start > at and text[start-1] in Letters: dec start
      let param = text.substr(start, close - 1)
      text = text.substr(0, close + 2) & first.replace("NAME", param) & text.substr(close + 3)
      return
    at = text.find(name, close)

proc forCollector(text: var string) =
  ## The collector of `--mm:refc` searches the stack of the processor for pointers. lengi knows the variables, so it
  ## gives the collector their values. What stands behind the `return` never runs.
  const Marker = "markStackAndRegisters_"
  if not text.contains(Marker): return
  let call = text.find(" gcMark_")
  let mark = if call < 0: -1 else: text.find('(', call)
  if mark < 0: return
  insertInto text, Marker, " int lengi_stack_word(long, void**); void* word; for (long i = 0; lengi_stack_word(i, &word); i++) " &
    text.substr(call + 1, mark - 1) & "(NAME, word); return; "
  insertInto text, "isOnStack_", " int lengi_is_variable(void*); return lengi_is_variable(NAME); "

proc withoutWideProduct(text: string): string =
  ## The hash of Nim 2 is the only place in its library with integers of 128 bits. A function of `clibrary.nim` does the same.
  const
    Start = "__uint128_t r = "
    Middle = "; r *= "
    Next = "; "
    Ending = " = (r >> 64) ^ r;"
  result = ""
  var at = 0
  while at >= 0:
    let first = text.find(Start, at)
    if first < 0: break
    let middle = text.find(Middle, first)
    let next = if middle < 0: -1 else: text.find(Next, middle + Middle.len)
    let ending = if next < 0: -1 else: text.find(Ending, next)
    let line = text.find('\n', first)
    if ending < 0 or (line >= 0 and line < ending):
      result.add text.substr(at, first)
      at = first + 1
      continue
    if result.len == 0: result.add "unsigned long multiply_and_fold(unsigned long, unsigned long);\n# 1 \"nim\"\n"
    result.add text.substr(at, first - 1) & text.substr(next + Next.len, ending - 1) & " = multiply_and_fold(" &
      text.substr(first + Start.len, middle - 1) & ", " & text.substr(middle + Middle.len, next - 1) & ");"
    at = ending + Ending.len
  result.add text.substr(at)

proc loadCFiles*(p: Program; dir: string) =
  ## `dir` is the folder with the Leng files. What cannot be read is kept in `cProblems`, for the message at a call of
  ## a function that is missing then.
  p.dir = dir
  if moduleEmits(p).len > 0: loadEmits p
  let folder = dir.strip(leading = false, chars = {'/'})
  var root = ""
  let sources = inputs(buildFile(dir), folder, root)
  if sources.len == 0:
    addLibrary p
    return
  let command = compilerCommand(dir)
  let temporary = writableName(dir)
  if root.len == 0 and not sources[0].path.startsWith("/") and not fileExists(sources[0].path):
    root = callFolder(folder, sources[0].path)
  for source in sources:
    var problem = ""
    var text = preprocessed(source, command, root, temporary, problem)
    if p.hasNim: forCollector text
    if problem.len > 0: p.cProblems.add problem
    else: addUnit p, source.path, (if p.hasNim: withoutWideProduct(text) else: text), root
  addLibrary p
  removeFiles temporary

proc cBody*(p: Program; s: SymId): Cursor =
  ## The whole proc for a function of a C file, a nil cursor for any other symbol.
  let f = p.cBodies.getOrDefault(s, CFunction(unit: 0, name: 0'i32))
  if f.unit == 0: default(Cursor) else: translate(p, p.cUnits[f.unit - 1], f.name)

proc definedAt*(p: Program; s: SymId): SrcPos =
  ## Where the body of a function of a C file begins. The place of its symbol can be an earlier declaration.
  let f = p.cBodies.getOrDefault(s, CFunction(unit: 0, name: 0'i32))
  if f.unit == 0: return noPos()
  let u = p.cUnits[f.unit - 1]
  let brace = u.names[int(f.name)].body
  if brace < 0'i32: return noPos()
  let t = u.w.tokens[int(brace)]
  result = SrcPos(file: ownFile(u.w.files[int(t.file)]), line: t.line, col: t.col)

proc callsAround*(p: Program; atEnd: bool): seq[SymId] =
  ## The functions of C files that run before `main`, or after it, in this order. A low priority is first at the start
  ## and last at the end.
  var found: seq[SymId] = @[]
  var priorities: seq[int32] = @[]
  for i in 0 ..< p.cUnits.len:
    let u = p.cUnits[i]
    for name in (if atEnd: u.destructors else: u.constructors):
      if not u.names[int(name)].isDefined: continue
      found.add u.names[int(name)].sym
      priorities.add (if atEnd: u.names[int(name)].last else: u.names[int(name)].first)
      var at = found.len - 1
      while at > 0 and priorities[at-1] > priorities[at]:
        swap found[at-1], found[at]
        swap priorities[at-1], priorities[at]
        dec at
  result = @[]
  for i in 0 ..< found.len: result.add found[if atEnd: found.len - 1 - i else: i]

proc whyMissing*(p: Program; name: string): string =
  ## Why a function of a C file may be missing, "" if the program has no C files.
  result = ""
  for i in 0 ..< p.cUnits.len:
    let u = p.cUnits[i]
    let why = u.whyUnknown(wordId(u.w, name))
    if why.len > 0: return why
  for i in 0 ..< p.cProblems.len: result.add " (" & p.cProblems[i] & ")"
