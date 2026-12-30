## Comments in the program that are meant for lengi. A block that lives until the end on purpose is marked on the line
## that allocates it, on the line of one of the calls that led there, or in a comment on a line of its own before that:
##
##   let cache = newCache()   # lengi: intended leak, all requests use it

import std / [syncio, strutils, tables, files, paths]
import values, memory

const Mark = "lengi: intended leak"

type
  Marks* = object
    files: Table[string, seq[int]]   ## by file: the lines with the mark, the first line is 1
    sites: Table[int32, bool]

proc initMarks*(): Marks = Marks(files: initTable[string, seq[int]](), sites: initTable[int32, bool]())

proc commentStart(line: string; inText: var bool): int =
  ## The first `#` that is not part of a string or of a character, -1 if there is none. `inText`: the line starts, and
  ## after the call the next line starts, inside of a string with three quotes.
  const Quotes = "\"\"\""
  const InNames = {'a'..'z', 'A'..'Z', '0'..'9', '_'}
  result = -1
  var i = 0
  while i < line.len:
    if inText:
      if line.continuesWith(Quotes, i):
        i += Quotes.len
        while i < line.len and line[i] == '"': inc i
        inText = false
      else: inc i
    elif line[i] == '#': return i
    elif line[i] == '"':
      if line.continuesWith(Quotes, i):
        inText = true
        i += Quotes.len
      else:
        let isRaw = i > 0 and line[i - 1] in InNames
        inc i
        while i < line.len and (line[i] != '"' or (isRaw and i + 1 < line.len and line[i + 1] == '"')):
          i += (if line[i] == '\\' and not isRaw or line[i] == '"': 2 else: 1)
        inc i
    elif line[i] == '\'' and (i == 0 or line[i - 1] notin InNames):
      inc i
      while i < line.len and line[i] != '\'': i += (if line[i] == '\\': 2 else: 1)
      inc i
    else: inc i

proc marksIn*(text: string): seq[int] =
  ## The lines that are marked. A comment on a line of its own marks the next line too.
  result = @[]
  if text.find(Mark) < 0: return
  var number = 0
  var inText = false
  for line in text.split('\n'):
    inc number
    let comment = commentStart(line, inText)
    if comment < 0: continue
    let rest = line.substr(comment)
    let at = rest.find(Mark)
    if at < 0: continue
    if rest.substr(rest.rfind('#', 0, at) + 1, at - 1).strip().len > 0: continue
    result.add number
    if line.substr(0, comment - 1).strip().len == 0: result.add number + 1

proc isMarked(m: var Marks; pos: SrcPos): bool =
  if pos.file.len == 0: return false
  if not m.files.hasKey(pos.file):
    m.files[pos.file] = newSeq[int](0)
    if fileExists(path(pos.file)):       # a pipe or a device could have no end
      try: m.files[pos.file] = marksIn(readFile(pos.file))
      except: discard
  result = m.files.getOrDefault(pos.file, newSeq[int](0)).find(int(pos.line)) >= 0

proc isIntended*(m: var Marks; memory: Memory; id: AllocId): bool =
  ## The block was allocated in a marked place.
  let site = int32(allocationSite(memory, id))
  if not m.sites.hasKey(site):
    var found = false
    for origin in origins(memory, id):
      found = found or isMarked(m, origin.pos)
      for caller in origin.callers: found = found or isMarked(m, caller)
    m.sites[site] = found
  result = m.sites.getOrDefault(site, false)
