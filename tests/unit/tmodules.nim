## tmodules OUT DIR...: checks two small modules written to the scratch folder OUT, then loads the programs
## in the folders DIR and checks the position and the declaration of every symbol in them.

import std / [syncio, cmdline, dirs, paths, sets, strutils]
import "../../src/modules"
import "../../src/values"

const
  # The position of `c` comes from a template, its file name holds the chain of expansions.
  ModuleA = """(.nif27)
(stmts@,1,dir/a.nim
 (type@2,1 :T.0. . (enum (u 8) (efld :Red.0. 0) (efld@4,1 :Blue.0. 7)))
 (gvar@,3 :g.0. . (i 64) f.0.modb)
 (gvar@,4 :h.0. . (i 64) 5)
 (const@,5 :c.0. . (i 64) 6)
 (gvar@,5 :errno.0. (pragmas (importc "stdin") (nodecl)) (i 32) .)
 (proc@,9 :main.0. (params) (i 32) (pragmas (exportc "main"))
  (stmts@2,1 (var@2,2 :x.0 . (i 64) 1)
   (asgn@8,K,__crucial\00tmpl.0.modb\01b.nim\0112\00b.nim x.0 g.0.) (ret 0))))
"""
  ModuleB = """(.nif27)
(stmts@,1,dir/b.nim
 (proc@,1 :f.0. . (i 64) (pragmas (importc)) .)
 (proc@,2 :k.0. . (i 64) (pragmas (exportc "kk")) (stmts (ret g.0.moda))))
"""

var
  tokens {.threadvar.}: int
  symbols {.threadvar.}: int
  failures {.threadvar.}: int

proc check(cond: bool; msg: string) =
  if not cond:
    inc failures
    if failures <= 40: echo "FAIL: ", msg

proc show(s: SrcPos): string = s.file & "(" & $s.line & ", " & $s.col & ")"

proc checkDepth(folder: string) {.raises.} =
  ## Deep trees get a message at once, before a step that needs a part of the stack for each level.
  const Limit = "a declaration has more than 3000 nested levels"
  for (levels, expected) in [(2900, ""), (3_000_000, Limit)]:
    let deep = repeat("(add (i 64) 1 ", levels) & "0" & repeat(")", levels)
    for (decl, value) in [(deep, "0"), ("0", deep)]:
      writeFile folder & "/deep.c.nif", "(.nif27)\n(stmts (gvar :g.0. . (i 64) " & decl &
        ")\n(proc :main.0. (params) (i 64) (pragmas (exportc \"main\")) (stmts (ret " & value & "))))\n"
      let e = loadProgram(newProgram(), folder)
      check e.endsWith(expected) and (e.len > 0) == (expected.len > 0), $levels & " nested levels: " & e
  removeFile path(folder & "/deep.c.nif")

proc checkPos(p: Program; c, dense: Cursor) =
  let info = rawLineInfo(dense)
  let pos = posOf(p, c)
  inc tokens
  if info.isValid:
    let expected = SrcPos(file: realFile(dense.pool.filenames[info.file]), line: info.line, col: info.col + 1'i32)
    check pos.file == expected.file and pos.line == expected.line and pos.col == expected.col,
      "position " & show(pos) & " instead of " & show(expected)
  else:
    check pos.file.len == 0, "position without line info"

proc compare(p: Program; c, dense: Cursor; locals: HashSet[SymId]) =
  ## `locals`: everything that is declared anywhere. Some parameters and labels have a module suffix.
  check c.kind == dense.kind, "different kinds of tokens"
  checkPos p, c, dense
  if c.kind == TagLit:
    var x = sub(c)
    var y = sub(dense)
    while x.hasMore and y.hasMore:
      compare p, x, y, locals
      skip x
      skip y
    check x.hasMore == y.hasMore, "different number of children"
  elif c.kind == Symbol:
    let s = symId(c)
    inc symbols
    check p.pool.symString(s) == symName(dense), "different symbols"
    check p.pool.symIsLocal(s) or hasDecl(p, s) or s in locals, "not declared: " & symName(dense)

proc collectDefs(c: Cursor; defs: var HashSet[SymId]) =
  if c.kind == SymbolDef: defs.incl symId(c)
  elif c.kind == TagLit:
    var x = sub(c)
    while x.hasMore:
      collectDefs x, defs
      skip x

proc checkProgram(dir: string) =
  var p = newProgram()
  let e = loadProgram(p, dir)
  check e.len == 0, e
  if e.len > 0: return
  var modules: seq[TokenBuf] = @[]
  var files: seq[string] = @[]
  check moduleFiles(dir, files) == "", "files of " & dir
  for f in files:
    modules.add parseFromFile(f, sharedPool = p.pool, sharedTags = createLengTagPool(),
                              denseLineInfo = true)
  var locals = initHashSet[SymId]()
  for i in 0 ..< modules.len: collectDefs beginRead(modules[i]), locals
  var seen = initHashSet[SymId]()
  for i in 0 ..< modules.len:
    var n = sub(beginRead(modules[i]))
    while n.hasMore:
      let s = symId(sub(n))
      let decl = findDecl(p, s)
      check not cursorIsNil(decl), "not declared: " & symName(sub(n))
      # several modules may have a copy of a type, the first one counts
      if not cursorIsNil(decl) and s notin seen: compare p, decl, n, locals
      seen.incl s
      skip n
  for s in initOrder(p): check findDecl(p, s).symKind in {GvarY, TvarY, ConstY}, "not a variable"

proc sym(p: Program; s: string): SymId = symId(p.pool, s)

proc checkSmall(dir: string) {.raises.} =
  writeFile(dir & "/moda.c.nif", ModuleA)
  writeFile(dir & "/modb.c.nif", ModuleB)
  var p = newProgram()
  let e = loadProgram(p, dir)
  check e == "", e
  if e.len > 0: return
  check mainProc(p) == sym(p, "main.0.moda"), "main"
  check findDecl(p, sym(p, "Blue.0.moda")).symKind == EfldY, "enum field"
  check enumBase(p, sym(p, "Blue.0.moda")).typeKind == UT, "base type of an enum field"
  check not hasDecl(p, sym(p, "x.0")), "a local symbol has no declaration"
  check importName(p, sym(p, "f.0.modb")) == "f", "importc without a name"
  check importName(p, sym(p, "errno.0.moda")) == "stdin", "importc with a name"
  check importName(p, sym(p, "g.0.moda")) == "", "not imported"
  check findExport(p, "kk") == sym(p, "k.0.modb"), "exportc"
  check symName(p, sym(p, "k.0.modb")) == "k", "readable name"
  var order = ""
  for s in initOrder(p): order.add symName(p, s)
  check order == "chg", "order of the initial values: " & order
  var decl = findDecl(p, mainProc(p))
  var body = takeProcDecl(decl).body
  check show(posOf(p, body)) == "dir/a.nim(11, 3)", show(posOf(p, body))
  body = sub(body)
  skip body
  check show(posOf(p, body)) == "b.nim(20, 9)", show(posOf(p, body))
  check show(posOf(p, sub(body))) == "b.nim(20, 9)", show(posOf(p, sub(body)))
  skip body
  check show(posOf(p, body)) == "dir/a.nim(11, 3)", show(posOf(p, body))
  var other = parseFromBuffer("(ret 1)", "x", 8, p.pool, p.tags)
  check posOf(p, beginRead(other)).file == "", "position of a node outside of the program"
  checkProgram dir

proc checkText(dir: string) {.raises.} =
  ## The end of a proc is found in text with quotes, comments and escaped parentheses.
  writeFile(dir & "/moda.c.nif", """(.nif27)
(stmts@,1,dir/a.nim
 (proc@,1 :odd.0. . (void) . (stmts (call odd.0. ") (( \22 #") (call odd.0. '\27')))
 (proc@,2#a ) comment# :next.0. . (void) . (stmts))
 (proc@,3 :main.0. . (i 32) (pragmas (exportc "main")) (stmts (ret 0))))
""")
  var p = newProgram()
  let e = loadProgram(p, dir)
  check e == "", e
  if e.len > 0: return
  for name in ["next.0.moda", "odd.0.moda", "main.0.moda"]:
    check findDecl(p, sym(p, name)).stmtKind == ProcS, "proc " & name
  checkProgram dir

proc checkDirective(dir: string) {.raises.} =
  ## The first directive can have a position and a comment.
  for behind in ["@1,2," & repeat('a', 9000), "#" & repeat('b', 9000) & "#"]:
    writeFile(dir & "/moda.c.nif", ModuleA.replace("(.nif27)", "(.nif27" & behind & ")"))
    writeFile(dir & "/modb.c.nif", ModuleB)
    var p = newProgram()
    check loadProgram(p, dir) == "", "a long first directive"
    check findDecl(p, sym(p, "main.0.moda")).stmtKind == ProcS, "main behind a long first directive"

proc checkErrors(dir: string) {.raises.} =
  check loadProgram(newProgram(), dir & "/missing") != "", "a missing folder must be an error"
  check loadProgram(newProgram(), dir) != "", "an empty folder must be an error"
  writeFile(dir & "/moda.c.nif", ModuleB)
  check loadProgram(newProgram(), dir) != "", "a program without main must be an error"
  writeFile(dir & "/modb.c.nif", "(.nif27)\n(stmts (call foo.c))\n")
  check loadProgram(newProgram(), dir) != "", "a statement at module level must be an error"
  writeFile(dir & "/modb.c.nif", ModuleB & ModuleB)
  check loadProgram(newProgram(), dir).contains("behind the end of the module"), "text behind the module is an error"
  let start = "(.nif27)\n(stmts\n (proc :f.0. . (i 64) . (stmts (ret 1)))\n"
  writeFile(dir & "/modb.c.nif", start & " (proc :f.0. . (i 64) . (stmts (ret 2))))\n")
  check loadProgram(newProgram(), dir).contains("declared twice"), "two procs with the same name must be an error"
  writeFile(dir & "/modb.c.nif", start)
  check loadProgram(newProgram(), dir).contains("unexpected end"), "a file that ends too early must be an error"
  writeFile(dir & "/modb.c.nif", "(stmts)\n")
  check loadProgram(newProgram(), dir).contains("not a NIF file"), "a file without a header must be an error"

proc main {.raises.} =
  let small = paramStr(1) & "/small"
  let bad = paramStr(1) & "/bad"
  createDir(path(small))
  createDir(path(bad))
  createDir(path(paramStr(1) & "/text"))
  createDir(path(paramStr(1) & "/directive"))
  createDir(path(paramStr(1) & "/deep"))
  checkSmall small
  checkText paramStr(1) & "/text"
  checkDirective paramStr(1) & "/directive"
  checkErrors bad
  checkDepth paramStr(1) & "/deep"
  for i in 2 .. paramCount(): checkProgram paramStr(i)
  echo paramCount() - 1, " programs, ", tokens, " positions, ", symbols, " symbols, ", failures, " failures"

try: main()
except: quit "tmodules: cannot write to the scratch folder"
if failures > 0: quit 1
