## For `--exclusive`: which parameters are `var` or `out`. In Leng they are pointers like any others, so this comes from
## the files `*.s.nif`, the checked source of the modules.

import std / [syncio, sets, dirs, paths, files, strutils]
import keephooks

const Routines* = ["proc", "func", "method", "converter"]

proc hexValue(c: char): int =
  case c
  of '0'..'9': ord(c) - ord('0')
  of 'A'..'F': ord(c) - ord('A') + 10
  else: 0

proc symbolAt*(s: string; at: int): string =
  ## Without the position behind it.
  result = ""
  var i = at
  while i < s.len and s[i] notin {'@', '~', ' ', '\n', '(', ')'}:
    if s[i] == '\\' and i + 2 < s.len:
      result.add chr((16 * hexValue(s[i+1]) + hexValue(s[i+2])) and 255)
      i += 3
    else:
      result.add s[i]
      inc i

proc tagAt*(s: string; at: int): string = symbolAt(s, at + 1)

proc typeOf*(s: string; param: int): int =
  ## `(param :name . . TYPE .)`
  skipSpace(s, skipNode(s, skipNode(s, skipNode(s, skipAtom(s, param + 1)))))

proc paramList*(s: string; name: int): int =
  ## Of the routine, -1 if it has none.
  result = skipAtom(s, name)
  for _ in 1 .. 3: result = skipNode(s, result)      # export marker, pattern, type variables
  result = skipSpace(s, result)
  if result >= s.len or s[result] != '(' or tagAt(s, result) != "params": result = -1

proc isVar(s: string; param: int): bool =
  let at = typeOf(s, param)
  result = at < s.len and s[at] == '(' and tagAt(s, at) in ["mut", "out"]

proc isOtherInstance*(s: string; name: int; modules: HashSet[string]): bool =
  ## An instance of a generic routine from another module than these.
  let types = skipSpace(s, skipNode(s, skipNode(s, skipAtom(s, name))))
  result = false
  if types < s.len and s[types] == '(' and tagAt(s, types) == "at":
    let generic = symbolAt(s, skipSpace(s, skipAtom(s, types + 1)))
    let module = generic.substr(generic.rfind('.') + 1)
    result = module.len > 0 and not modules.contains(module)

proc isForeign(s: string; name: int; modules: HashSet[string]): bool =
  ## The compiler has made the routine itself, or it is an instance of a generic one from another module than these.
  s[name + 1] == '=' or isOtherInstance(s, name, modules)

proc addVarParams(s, module: string; modules: HashSet[string]; dest: var HashSet[string]) =
  var at = 0
  while at < s.len:
    if s[at] in {'"', '\''}: at = skipText(s, at)
    elif s[at] == '(' and tagAt(s, at) in Routines:
      let name = skipSpace(s, skipAtom(s, at + 1))
      if name < s.len and s[name] == ':' and not isForeign(s, name, modules):
        var symbol = symbolAt(s, name + 1)
        if symbol.endsWith("."): symbol.add module
        var k = paramList(s, name)
        if k >= 0:
          let stop = skipNode(s, k)
          k = skipSpace(s, skipAtom(s, k + 1))
          while k < stop and s[k] == '(':
            let param = skipSpace(s, skipAtom(s, k + 1))
            if param < s.len and s[param] == ':' and isVar(s, k):
              dest.incl symbol & " " & symbolAt(s, param + 1)
            k = skipSpace(s, skipNode(s, k))
      at = skipAtom(s, at + 1)
    else: inc at

proc sources*(folder: string; files: var seq[string]; modules: var HashSet[string]) {.raises.} =
  const Ending = ".s.nif"
  for kind, file in walkDir(path(folder)):
    let name = $file
    if kind == pcFile and name.endsWith(Ending) and fileExists(file):
      files.add name
      modules.incl name.substr(name.rfind('/') + 1, name.len - Ending.len - 1)

proc hasSources*(folder: string): bool =
  var files: seq[string] = @[]
  var modules = initHashSet[string]()
  try: sources folder, files, modules
  except: discard
  result = files.len > 0

proc varParams*(folder: string): HashSet[string] =
  ## `PROC PARAMETER` by symbol, of the modules whose `*.s.nif` are in the folder.
  result = initHashSet[string]()
  var files: seq[string] = @[]
  var modules = initHashSet[string]()
  try:
    sources folder, files, modules
    for name in files:
      addVarParams readFile(name), name.substr(name.rfind('/') + 1, name.len - 7), modules, result
  except: discard

proc needsCall(s: string; name: int): bool =
  ## The routine has a parameter that is `var`, or that may be passed as a pointer because it is large.
  const Named = {'a'..'z', 'A'..'Z', '_', '\\', '`'}
  result = false
  let list = paramList(s, name)
  if list < 0: return
  let stop = skipNode(s, list)
  var at = skipSpace(s, skipAtom(s, list + 1))
  while at < stop and s[at] == '(':
    let ty = typeOf(s, at)
    if ty < stop and (s[ty] in Named or s[ty] == '(' and tagAt(s, ty) in ["mut", "out", "tuple", "array", "at"]):
      return true
    at = skipSpace(s, skipNode(s, at))

proc keepCalls(s: var string; modules: HashSet[string]): bool =
  ## Gives these routines the pragma `noinline`.
  result = false
  var at = 0
  while at < s.len:
    if s[at] in {'"', '\''}: at = skipText(s, at)
    elif s[at] == '(' and tagAt(s, at) in Routines:
      let name = skipSpace(s, skipAtom(s, at + 1))
      if name < s.len and s[name] == ':' and not isForeign(s, name, modules) and needsCall(s, name):
        let changed = keepHook(s, at, name)
        if changed.len > 0:
          overwrite s, at, changed
          result = true
      at = skipAtom(s, at + 1)
    else: inc at

type
  OldFile* = object
    name*, content*: string

proc restore*(files: seq[OldFile]): string =
  ## Returns "" or the error message.
  result = ""
  for f in files:
    if not rewrite(f.name, f.content): result = "cannot restore the files of the compiler"

proc keepCalls*(folder: string; old: var seq[OldFile]): string =
  ## Changes the files `*.s.nif` so that the calls are not replaced by the code of the routines. Returns "" or the error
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
      if keepCalls(s, modules):
        rewriteOrRaise file, s
        old.add OldFile(name: file, content: before)
  except:
    discard restore(old)
    result = "cannot change the files of the compiler in " & folder
