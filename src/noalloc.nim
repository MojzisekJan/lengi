## The procs with the pragma `noAlloc`: they and what they call must not allocate on the heap. A program declares the
## pragma itself, with `template noAlloc() {.pragma.}`. Leng has no trace of it, so the names come from the files
## `*.s.nif`, the checked source of the modules of the program.

import std / [syncio, sets, dirs, paths, files, strutils]
import keephooks, varparams, hostfiles

const Use = " noAlloc."        ## the pragma as an argument: `(pragma@2 noAlloc.0.module)`

proc cFind(text, part: cstring): pointer {.importc: "strstr", header: "<string.h>".}

proc wholeFile(name: string): string =
  ## In one piece with a zero behind it, or "". Every start of lengi reads these files, so it has to be cheap.
  const AtEnd = 2'i32
  var path = name
  let fd = hostOpen(path.toCString, 0'i32)
  if fd < 0'i32: return ""
  let size = hostSeek(fd, 0, AtEnd)
  result = ""
  if size > 0:
    let p = beginStore(result, size + 1)
    let isRead = p != nil and hostPread(fd, cast[pointer](p), size, 0) == size
    if isRead: p[size] = '\0'
    endStore result
    if not isRead: result = ""
  discard hostClose(fd)

proc usesMark(text: string): bool =
  ## Does not copy the text to add a zero.
  var part = Use
  result = text.len > 0 and cFind(cast[cstring](text.readRawData), part.toCString) != nil

proc pragmasOf(s: string; name: int): int =
  ## `(proc :name export pattern typevars params type pragmas`
  result = skipAtom(s, name)
  for _ in 1 .. 5: result = skipNode(s, result)
  result = skipSpace(s, result)

proc isGeneric(s: string; name: int): bool =
  ## Only its instances run.
  let types = skipSpace(s, skipNode(s, skipNode(s, skipAtom(s, name))))
  result = types < s.len and s[types] == '(' and symbolAt(s, types + 1) == "typevars"

proc isMarked(s: string; name: int): bool =
  let first = pragmasOf(s, name)
  if first < 0 or first >= s.len or s[first] != '(': return false
  let last = skipNode(s, first) - 1      # not the whole file, which would be read again for each proc
  if last <= first: return false
  let use = s.find(Use, first, last)
  result = use >= 0 and s.rfind('(', 0, use) == s.rfind("(pragma", 0, use)

proc addMarked(s, module: string; dest: var HashSet[string]) =
  var at = 0
  while at < s.len:
    if s[at] in {'"', '\''}: at = skipText(s, at)
    elif s[at] == '(':
      let name = skipSpace(s, skipAtom(s, at + 1))
      if name < s.len and s[name] == ':' and symbolAt(s, at + 1) in Routines and isMarked(s, name) and
          not isGeneric(s, name):
        var symbol = symbolAt(s, name + 1)
        if symbol.endsWith("."): symbol.add module
        dest.incl symbol
      at = skipAtom(s, at + 1)
    else: inc at

proc noAllocProcs*(folder: string): HashSet[string] =
  ## The symbols of the marked procs in the modules whose `*.s.nif` are in the folder.
  const Ending = ".s.nif"
  result = initHashSet[string]()
  try:
    for kind, file in walkDir(path(folder)):
      let name = $file
      if kind == pcFile and name.endsWith(Ending) and fileExists(file):
        let text = wholeFile(name)
        if usesMark(text):
          addMarked text, name.substr(name.rfind('/') + 1, name.len - Ending.len - 1), result
  except: discard

proc shortName*(symbol: string): string =
  ## As in the source.
  let dot = symbol.find('.')
  result = if dot > 0: symbol.substr(0, dot - 1) else: symbol
