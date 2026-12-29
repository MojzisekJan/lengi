## Which lines of the program ran, for `--coverage`.
##
## With this option each statement outside of the standard library begins with `OpSeen`. A run is often one of several: a
## seed, a program of `lengi test`, or a process that the program made. So each of them adds its lines to one file in
## memory, see `keepLines` in messages.nim, and the first process of lengi puts them together at the end.
##
## At the end there is a second list: what the program takes for granted. These are `assume` when nothing tests it, and lines
## with `cast`, `addr` or an index into a pointer that did not run, so that nothing is known about them.
##
## A line counts as one that ran as soon as one statement on it has run, in any instance of a generic proc.

import std / [tables, sets, algorithm, strutils, syncio]
import values, messages, modules, cfiles, code, emitter, report, varparams, contracts

type
  Line = object
    file: string
    line: int
    owner: int             ## index in the list of procs
    ran: bool

  Owner = object
    name, file: string
    ran: bool

  Gap = object
    ## Lines that did not run, with none between them that did.
    file: string
    first, last: int
    whole: string          ## the proc, if none of its lines ran

  Granted = object
    untested: seq[Line]    ## with `assume`
    unsafe: seq[Line]      ## that did not run

const Separator = '\t'

proc isOwn*(file: string): bool =
  ## Not a header of the system, and not the C code that lengi adds.
  file.len > 0 and file[0] != '<' and not file.startsWith("/usr/") and libraryPart(file) < 0

proc isWritten*(m: Machine; decl: Cursor; name: string): bool =
  ## The compiler makes hooks such as `=destroy` for a type, with the places of its fields.
  var source = ""
  not name.startsWith("=") or sourceLine(posOf(m.prog, decl), source) and source.contains(name)

proc addStatements(m: Machine; n: Cursor; start: NifLineInfo; places: var seq[SrcPos]) =
  if n.kind != TagLit: return
  const Lists = {StmtsS, ScopeS, AlwaysS}
  var k = sub(n)
  while k.hasMore:
    var place = k
    if (n.stmtKind in Lists or k.stmtKind in Lists) and placeOfStatement(m, k, start, place):
      let pos = posOf(m.prog, place)
      if isOwn(pos.file): places.add pos
    addStatements m, k, start, places
    skip k

proc text(pos: SrcPos): string = $pos.line & Separator & pos.file

proc addSourceStatements(m: Machine; n: Cursor; places: var seq[SrcPos]) =
  ## As `addStatements` for the tree of a checked module.
  if n.kind != TagLit: return
  let isList = n.stmtKind == StmtsS
  var k = sub(n)
  while k.hasMore:
    if isList and k.kind == TagLit and rawLineInfo(k).isValid: places.add posOf(m.prog, k)
    addSourceStatements m, k, places
    skip k

proc addGranted(m: Machine; n: Cursor; statement: SrcPos; isListed: bool; note: var string) =
  ## `n` is a part of a checked module. `isListed`: of a list of statements.
  if n.kind != TagLit: return
  let tag = m.prog.tags.tagName(n.cursorTagId)
  if tag in ["type", "template", "macro", "pragmas"]: return
  let pos = if rawLineInfo(n).isValid: posOf(m.prog, n) else: statement
  let own = if isListed: pos else: statement
  if tag == "assume":
    var source = ""      # the compiler adds more of them for loops
    if isOwn(pos.file) and not m.contracts.on and sourceLine(pos, source) and source.contains("assume"):
      note.add "assume" & Separator & text(pos) & "\n"
  elif tag in ["cast", "addr", "pat"] and isOwn(pos.file) and pos.file == own.file:
    note.add "unsafe" & Separator & $own.line & Separator & text(pos) & "\n"
  var k = sub(n)
  while k.hasMore:
    addGranted m, k, own, tag in ["stmts", "scope"], note
    skip k

proc isEntry(m: Machine; symbol: string; known: HashSet[string]): bool =
  ## The compiler splits a proc with `requires`: calls that it has proven go to the code in the second part, and the first
  ## one may never be called. `--contracts` does it too.
  isTester(m.contracts, symbol) or known.contains(derived(symbol, "body"))

proc routines(m: Machine; root: Cursor): seq[Cursor] =
  result = @[]
  var n = sub(root)
  while n.hasMore:
    if n.kind == TagLit and m.prog.tags.tagName(n.cursorTagId) in ["proc", "func", "method", "converter", "iterator"]:
      result.add n
    skip n

proc symbols(m: Machine; decls: seq[Cursor]): HashSet[string] =
  result = initHashSet[string]()
  for n in decls: result.incl m.prog.pool.symString(symId(sub(n), m.prog.pool))

proc noteSources(m: Machine; folder: string; note: var string) =
  ## The compiler leaves out a proc that the program does not use. The files `*.s.nif` in the folder still have it.
  var files: seq[string] = @[]
  var modules = initHashSet[string]()
  try: sources folder, files, modules
  except: discard
  for file in files:
    let root = parseSource(m.prog, file)
    if root.kind != TagLit or not isOwn(posOf(m.prog, root).file): continue
    addGranted m, root, posOf(m.prog, root), false, note
    let decls = routines(m, root)
    let known = symbols(m, decls)
    for n in decls:
      let s = symId(sub(n), m.prog.pool)
      let name = symName(m.prog, s)
      var places: seq[SrcPos] = @[]
      if not isEntry(m, m.prog.pool.symString(s), known) and isWritten(m, n, name): addSourceStatements m, n, places
      if places.len > 0 and isOwn(places[0].file):
        note.add "source" & Separator & name & Separator & places[0].file & "\n"
        for pos in places:
          if pos.file == places[0].file: note.add "line" & Separator & text(pos) & "\n"

proc noteLines*(m: Machine; withAll: bool; sources: string) =
  ## At the end of a run. `withAll` also writes which lines there are, with the proc before them. `sources` is the folder
  ## with the checked modules, if there are any.
  var note = ""
  if withAll:
    parseAll m.prog
    var known = initHashSet[string]()
    for s in procSyms(m.prog): known.incl m.prog.pool.symString(s)
    for s in procSyms(m.prog):
      let name = symName(m.prog, s)
      if isEntry(m, m.prog.pool.symString(s), known) or not isWritten(m, findDecl(m.prog, s), name): continue
      var decl = if m.prog.cBodies.len > 0: cBody(m.prog, s) else: default(Cursor)
      if cursorIsNil(decl): decl = findDecl(m.prog, s)
      let whole = decl
      let start = startOfBody(m, takeProcDecl(decl).body)
      if not start.isValid: continue
      var places: seq[SrcPos] = @[]
      addStatements m, whole, start, places
      if places.len == 0: continue
      note.add "proc" & Separator & name & Separator & places[0].file & "\n"
      for pos in places: note.add "line" & Separator & text(pos) & "\n"
    noteSources m, sources, note
  var last = ""
  for i in 0 ..< m.seen.len:
    if not m.seen[i].ran: continue
    let pos = posOf(m.prog, m.seen[i].node)
    let line = text(pos)
    if line != last and isOwn(pos.file): note.add "ran" & Separator & line & "\n"
    last = line
  if not addLines(note): writeMessage "lengi: the lines of a run could not be kept, --coverage is not complete\n"

proc compareLines(a, b: Line): int =
  result = cmp(a.file, b.file)
  if result == 0: result = cmp(a.line, b.line)

proc cmpInts(a, b: int): int = cmp(a, b)

proc numberIn(s: string): int =
  ## The digits at the start.
  result = 0
  for c in s:
    if c notin {'0'..'9'} or result > 99_999_999: return
    result = 10 * result + ord(c) - ord('0')

proc isNote(line: string): bool =
  ## A program can write to the file of the notes through `/proc/self/fd`, also in the sandbox.
  let parts = line.split(Separator)
  if parts[0] in ["source", "proc", "line", "ran", "assume"]: parts.len >= 3
  else: parts[0] == "unsafe" and parts.len >= 4

proc addUnused(notes: seq[string]; known: var Table[string, seq[int]]; lines: var seq[Line]; owners: var seq[Owner]) =
  ## The procs in the sources with no line between their first and last one that a program had. `notes` has them one after
  ## the other.
  var i = 0
  while i < notes.len:
    let parts = notes[i].split(Separator)     # source, name, file
    inc i
    var numbers: seq[int] = @[]
    while i < notes.len and notes[i].startsWith("line"):
      numbers.add numberIn(notes[i].substr("line".len + 1))
      inc i
    if numbers.len == 0 or parts.len != 3: continue
    sort numbers, cmpInts
    let own = known.getOrDefault(parts[2], @[])
    var isUsed = false
    for line in own:
      if line >= numbers[0] and line <= numbers[numbers.len - 1]: isUsed = true
    if isUsed: continue
    owners.add Owner(name: parts[1], file: parts[2], ran: false)
    var all = own
    for k in 0 ..< numbers.len:
      if k == 0 or numbers[k] != numbers[k - 1]:
        lines.add Line(file: parts[2], line: numbers[k], owner: owners.len - 1, ran: false)
        all.add numbers[k]
    known[parts[2]] = all

proc granted(notes: string; lines: seq[Line]): Granted =
  ## Each line once, sorted.
  result = Granted(untested: @[], unsafe: @[])
  var ran = initTable[string, bool]()
  for one in lines: ran[$one.line & Separator & one.file] = one.ran
  var seen = initHashSet[string]()
  for note in splitLines(notes):
    if not (note.startsWith("assume") or note.startsWith("unsafe")) or seen.contains(note) or not isNote(note): continue
    seen.incl note
    let parts = note.split(Separator)
    let file = parts[parts.len - 1]
    let place = Line(file: file, line: numberIn(parts[parts.len - 2]), owner: -1, ran: false)
    if parts.len == 3: result.untested.add place
    elif parts.len == 4 and not ran.getOrDefault(parts[1] & Separator & file, true) and
        not ran.getOrDefault(parts[2] & Separator & file, false) and result.unsafe.find(place) < 0:
      result.unsafe.add place
  sort result.untested, compareLines
  sort result.unsafe, compareLines

proc collect(notes: string; owners: var seq[Owner]): seq[Line] =
  ## Each line once, sorted.
  result = @[]
  var places = initTable[string, int]()
  var ran = initTable[string, bool]()
  var procs = initTable[string, int]()
  var waiting = Owner(name: "", file: "", ran: false)
  var owner = -1
  var known = initTable[string, seq[int]]()     ## the lines of each file
  var unused: seq[string] = @[]
  var isSource = false
  for note in splitLines(notes):
    if not isNote(note): continue
    let kind = note.find(Separator)
    let rest = note.substr(kind + 1)
    let middle = rest.find(Separator)
    if note.startsWith("assume") or note.startsWith("unsafe"): continue
    if note.startsWith("source"): isSource = true
    elif not note.startsWith("line"): isSource = false
    if isSource: unused.add note
    elif note.startsWith("ran"): ran[rest] = true
    elif note.startsWith("proc"):
      waiting = Owner(name: rest.substr(0, middle - 1), file: rest.substr(middle + 1), ran: false)
      owner = -1
    else:
      if owner < 0:      # instances of a generic proc begin at the same line
        let key = waiting.name & Separator & rest
        owner = procs.getOrDefault(key, -1)
        if owner < 0:
          owner = owners.len
          procs[key] = owner
          owners.add waiting
      if not places.hasKey(rest):
        places[rest] = result.len
        let file = rest.substr(middle + 1)
        result.add Line(file: file, line: numberIn(rest), owner: owner, ran: false)
        var all = known.getOrDefault(file, @[])
        all.add numberIn(rest)
        known[file] = all
  for i in 0 ..< result.len:
    if ran.hasKey($result[i].line & Separator & result[i].file):
      result[i].ran = true
      owners[result[i].owner].ran = true
  addUnused unused, known, result, owners
  sort result, compareLines

proc isApart(a, b: Line): bool =
  ## There is something between the two lines, such as the condition of an `elif`, that nothing is known about.
  result = false
  var source = ""
  for line in a.line + 1 ..< b.line:
    if not sourceLine(SrcPos(file: a.file, line: int32(line), col: 1'i32), source): return true
    let text = source.strip()
    if text.len > 0 and not text.startsWith("#") and not text.startsWith("//"): return true

proc gaps(lines: seq[Line]; owners: seq[Owner]): seq[Gap] =
  result = @[]
  var before = -1          ## the owner of the line before, if that did not run
  for k in 0 ..< lines.len:
    let one = lines[k]
    let i = result.len - 1
    let isWhole = not one.ran and not owners[one.owner].ran
    if one.ran: before = -1
    elif before == one.owner and result[i].file == one.file and (isWhole or not isApart(lines[k - 1], one)):
      result[i].last = one.line
    else:
      before = one.owner
      result.add Gap(file: one.file, first: one.line, last: one.line,
                     whole: (if isWhole: owners[one.owner].name else: ""))

proc table(lines: seq[Line]; missed: seq[Gap]; ran: int): string =
  result = "lengi: " & $ran & " of " & plural(lines.len, "line") & " ran"
  if missed.len == 0: return result & "\n"
  result.add ", these did not:\n"
  var places: seq[string] = @[]
  var width = 0
  for gap in missed:
    var place = shortFile(gap.file) & "(" & $gap.first
    if gap.last > gap.first: place.add "-" & $gap.last
    place.add ")"
    width = max(width, place.len)
    places.add place
  for i in 0 ..< missed.len:
    result.add "  " & places[i] & repeat(' ', width - places[i].len) & "  "
    if missed[i].whole.len > 0: result.add printable(missed[i].whole) & " was not called"
    else:
      for line in missed[i].first .. missed[i].last:       # a body may begin with a comment
        var source = ""
        if sourceLine(SrcPos(file: missed[i].file, line: int32(line), col: 1'i32), source) and
            not source.strip().startsWith("#"):
          result.add printable(source.strip())
          break
    result.add "\n"

proc listing(title: string; lines: seq[Line]): string =
  const Most = 20
  if lines.len == 0: return ""
  result = title & "\n"
  for i in 0 ..< min(lines.len, Most):
    var source = ""
    discard sourceLine(SrcPos(file: lines[i].file, line: int32(lines[i].line), col: 1'i32), source)
    result.add "  " & shortFile(lines[i].file) & "(" & $lines[i].line & ")  " & printable(source.strip()) & "\n"
  if lines.len > Most: result.add "  and " & $(lines.len - Most) & " more\n"

proc jsonLines(lines: seq[Line]): string =
  result = "["
  for i in 0 ..< lines.len:
    result.add (if i > 0: ",{\"file\":" else: "{\"file\":")
    addJson result, lines[i].file
    result.add ",\"line\":" & $lines[i].line & "}"
  result.add "]"

proc json(lines: seq[Line]; missed: seq[Gap]; ran: int; g: Granted): string =
  result = "{\"kind\":\"coverage\",\"lines\":" & $lines.len & ",\"ran\":" & $ran & ",\"missed\":["
  for i in 0 ..< missed.len:
    result.add (if i > 0: ",{\"file\":" else: "{\"file\":")
    addJson result, missed[i].file
    result.add ",\"first\":" & $missed[i].first & ",\"last\":" & $missed[i].last & ",\"uncalled\":"
    if missed[i].whole.len > 0: addJson result, missed[i].whole
    else: result.add "null"
    result.add "}"
  result.add "],\"untested\":" & jsonLines(g.untested) & ",\"unsafe\":" & jsonLines(g.unsafe) & "}\n"

proc printCoverage*(style: Style) =
  var owners: seq[Owner] = @[]
  let lines = collect(keptLines(), owners)
  var ran = 0
  for one in lines:
    if one.ran: inc ran
  if lines.len == 0: return      # no program ran
  let missed = gaps(lines, owners)
  let g = granted(keptLines(), lines)
  flushFile stdout
  if style.json: stderr.write json(lines, missed, ran, g)
  else:
    stderr.write table(lines, missed, ran)
    stderr.write listing("lengi: nothing tested these assumptions, see --contracts:", g.untested)
    stderr.write listing("lengi: these lines with `cast`, `addr` or an index into a pointer did not run:", g.unsafe)
