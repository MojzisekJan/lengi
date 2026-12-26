## The procs with the pragma `noAlloc`: they and what they call must not allocate on the heap. A program declares the
## pragma itself, with `template noAlloc() {.pragma.}`. Leng has no trace of it, so the names come from the files
## `*.s.nif`, the checked source of the modules of the program.

import std / [syncio, sets, dirs, paths, strutils]
import keephooks

const
  Routines = ["proc", "func", "method", "converter"]
  Use = " noAlloc."        ## the pragma as an argument: `(pragma@2 noAlloc.0.module)`

proc cOpen(path: cstring; flags: int32): int32 {.importc: "open", header: "<fcntl.h>".}
proc cSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc cPread(fd: int32; p: pointer; n, offset: int): int {.importc: "pread", header: "<unistd.h>".}
proc cClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc cFind(text, part: cstring): pointer {.importc: "strstr", header: "<string.h>".}

proc wholeFile(name: string): string =
  ## In one piece, or "". Every start of lengi reads these files, so it has to be cheap.
  const AtEnd = 2'i32
  var path = name
  let fd = cOpen(path.toCString, 0'i32)
  if fd < 0'i32: return ""
  let size = cSeek(fd, 0, AtEnd)
  result = newString(max(size, 0))
  if size > 0 and cPread(fd, cast[pointer](result.toCString), size, 0) != size: result = ""
  discard cClose(fd)

proc usesMark(text: var string): bool =
  var part = Use
  result = text.len > 0 and cFind(text.toCString, part.toCString) != nil

proc hexValue(c: char): int =
  case c
  of '0'..'9': ord(c) - ord('0')
  of 'A'..'F': ord(c) - ord('A') + 10
  else: 0

proc symbolAt(s: string; at: int): string =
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
      if kind == pcFile and name.endsWith(Ending):
        var text = wholeFile(name)
        if usesMark(text):
          addMarked text, name.substr(name.rfind('/') + 1, name.len - Ending.len - 1), result
  except: discard

proc shortName*(symbol: string): string =
  ## As in the source.
  let dot = symbol.find('.')
  result = if dot > 0: symbol.substr(0, dot - 1) else: symbol
