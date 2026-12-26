## For `--laws`: finds the procs `==`, `<`, `<=`, `hash` and those that compare for a sort, in the checked source of the
## modules, the files `*.s.nif`. In Leng a `distinct string` is a `string`, so only the source tells which `==` and
## `hash` belong together. The procs also get the pragma `noinline` there, else most of them are gone in Leng.

import std / [syncio, sets, tables, strutils]
import laws, keephooks, varparams

proc typeText(s: string; at: int; module: string): string =
  ## The type without the positions.
  let i = skipSpace(s, at)
  if i >= s.len: return ""
  if s[i] != '(':
    result = symbolAt(s, i)
    if result.len > 1 and result.endsWith("."): result.add module
    return
  result = "(" & tagAt(s, i)
  let stop = skipNode(s, i)
  var k = skipSpace(s, skipAtom(s, i + 1))
  while k < stop and s[k] != ')':
    result.add ' '
    result.add typeText(s, k, module)
    k = skipSpace(s, skipNode(s, k))
  result.add ')'

proc baseName(symbol: string): string =
  ## Before the first dot with a digit behind it.
  result = symbol
  for i in 0 ..< symbol.len - 1:
    if symbol[i] == '.' and symbol[i+1] in {'0'..'9'}: return symbol.substr(0, i - 1)

proc isComparison(name: string): bool =
  let s = name.toLowerAscii
  s.startsWith("cmp") or s.startsWith("compare")

proc lawSource(s: string; name: int; module: string; dest: var LawSource): bool =
  ## Reads the signature of the routine.
  result = false
  let symbol = baseName(symbolAt(s, name + 1))
  let types = skipSpace(s, skipNode(s, skipNode(s, skipAtom(s, name))))
  if types < s.len and s[types] == '(' and tagAt(s, types) == "typevars": return   # only its instances run
  let list = paramList(s, name)
  if list < 0: return
  let stop = skipNode(s, list)
  var params: seq[string] = @[]
  var k = skipSpace(s, skipAtom(s, list + 1))
  while k < stop and s[k] == '(' and params.len < 3:
    params.add typeText(s, typeOf(s, k), module)
    k = skipSpace(s, skipNode(s, k))
  if params.len == 0 or params.len > 2 or params[0] != params[params.len-1]: return
  for tag in ["(mut ", "(out ", "(sink ", "(varargs "]:
    if params[0].startsWith(tag): return
  let answer = typeText(s, stop, module)
  let isNumber = answer.startsWith("(i ") or answer.startsWith("(u ")
  dest.typ = params[0]
  dest.named = true
  if params.len == 1:
    dest.kind = HashProc
    return symbol == "hash" and isNumber
  case symbol
  of "==": dest.kind = EqualProc
  of "<": dest.kind = LessProc
  of "<=": dest.kind = AtMostProc
  else:
    dest.kind = CompareProc
    dest.named = isComparison(symbol)
    return answer.startsWith("(i ")
  result = answer == "(bool)"

template eachLaw(s: string; module: string; modules: HashSet[string]; at, name, found, body: untyped) {.untyped.} =
  var at = 0
  while at < s.len:
    if s[at] in {'"', '\''}: at = skipText(s, at)
    elif s[at] == '(' and tagAt(s, at) in Routines:
      let name = skipSpace(s, skipAtom(s, at + 1))
      var found = LawSource(kind: EqualProc, typ: "", own: false, named: false)
      if name < s.len and s[name] == ':' and lawSource(s, name, module, found):
        found.own = not isOtherInstance(s, name, modules)
        body
      at = skipAtom(s, at + 1)
    else: inc at

proc moduleOf(file: string): string = file.substr(file.rfind('/') + 1, file.len - ".s.nif".len - 1)

proc lawSources*(folder: string): Table[string, LawSource] =
  ## By symbol, of the modules whose `*.s.nif` are in the folder.
  result = initTable[string, LawSource]()
  var files: seq[string] = @[]
  var modules = initHashSet[string]()
  try:
    sources folder, files, modules
    for file in files:
      let s = readFile(file)
      let module = moduleOf(file)
      eachLaw s, module, modules, at, name, found:
        var symbol = symbolAt(s, name + 1)
        if symbol.endsWith("."): symbol.add module
        result[symbol] = found
  except: discard

proc keepLaws*(folder: string; old: var seq[OldFile]): string =
  ## Changes the files `*.s.nif` so that no call of these procs is replaced by their code. Returns "" or the error
  ## message. `old`: the changed files as they were.
  old = @[]
  result = ""
  var files: seq[string] = @[]
  var modules = initHashSet[string]()
  try:
    sources folder, files, modules
    for file in files:
      let before = readFile(file)
      var s = before
      var some = false
      eachLaw s, moduleOf(file), modules, at, name, found:
        let changed = if found.named: keepHook(s, at, name) else: ""
        if changed.len > 0:
          s = s.substr(0, at - 1) & changed & s.substr(at + changed.len)
          some = true
      if some:
        writeFile file, s
        old.add OldFile(name: file, content: before)
  except: result = "cannot change the files of the compiler in " & folder
