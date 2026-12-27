## `lengi test --budget`: a program fails if it needs more than the numbers in the file `costs.txt` next to it.
##
## A run writes a `note` with what it cost, in the format of an entry of the file, and `lengi test` compares both. The
## first line of an entry has the sums that count. The lines below it say where the most of them come from, so that a
## message can name the lines that have changed. They have the text of the source line and no number, because a line
## moves with every edit above it.
##
## Numbers of heap blocks and of steps are the same in every run of a program that only depends on its input. For any
## other the file says `varies` instead of a number, which `--budget:accept` finds out with a second run.

import std / [syncio, strutils, tables, algorithm]
import values, memory, report, calls

const
  FileName = "/costs.txt"
  StoredLines = 10       ## most places of a program in the file
  StoredProcs = 5
  Varies = "varies"
  Header = """
# What the programs in this folder cost in lengi. `lengi test --budget` fails if one of them needs more than this.
# `lengi test --budget:accept` writes the file again and keeps the limits in the line `allowed more`.
"""

type
  Kind* = enum
    Blocks = "blocks", Bytes = "bytes", CopiedBytes = "copied", Needless = "needless", Steps = "steps"

  Counts = array[Kind, int]

  Place = object
    ## A line that allocates, or a proc with its steps.
    file, text: string
    line: int              ## 0 in the file
    counts: Counts

  Entry* = object
    name*: string          ## of the program, without the folder
    counts: Counts
    varying: set[Kind]
    places: seq[Place]

  Costs* = object
    path: string
    compiler: string       ## that made the programs
    allowed: Counts        ## in percent
    entries: seq[Entry]

proc emptyCounts(): Counts = default(Counts)

proc newEntry(name: string): Entry = Entry(name: name, counts: emptyCounts(), varying: {}, places: @[])

# The text of an entry

proc showCounts(counts: Counts; varying: set[Kind]; all: bool): string =
  result = ""
  for k in Kind:
    if all or counts[k] > 0:
      if result.len > 0: result.add ", "
      result.add $k & " " & (if k in varying: Varies else: $counts[k])

proc place(p: Place): string =
  p.file & (if p.line > 0: "(" & $p.line & ")" else: "")

proc show(e: Entry): string =
  result = e.name & ": " & showCounts(e.counts, e.varying, true) & "\n"
  for p in e.places:
    result.add "  " & showCounts(p.counts, {}, false) & " | " & place(p) & (if p.text.len > 0: " | " & p.text else: "") & "\n"

proc readNumber(s: string; dest: var int): bool =
  try: dest = parseInt(s)
  except: return false
  result = dest >= 0

proc readCounts(s: string; counts: var Counts; varying: var set[Kind]; unit = ""): bool =
  ## `blocks 12, bytes 300`, or with `unit` ` %`: `blocks 0 %, bytes 5 %`.
  for part in s.split(", "):
    let space = part.find(' ')
    if space < 0 or not part.endsWith(unit): return false
    var found = false
    for k in Kind:
      if part.substr(0, space - 1) != $k: continue
      let number = part.substr(space + 1, part.len - unit.len - 1)
      if number == Varies: varying.incl k
      elif not readNumber(number, counts[k]): return false
      found = true
    if not found: return false
  result = true

proc readPlace(line: string; dest: var Place): bool =
  let first = line.find(" | ")
  if first < 0: return false
  var second = line.find(" | ", first + 3)
  if second < 0: second = line.len      # the source of the library is not shown
  var none: set[Kind] = {}
  dest = Place(file: line.substr(first + 3, second - 1), text: line.substr(second + 3), line: 0, counts: emptyCounts())
  let open = dest.file.rfind('(')
  if open > 0 and dest.file.endsWith(")") and readNumber(dest.file.substr(open + 1, dest.file.len - 2), dest.line):
    dest.file.setLen open
  result = readCounts(line.substr(0, first - 1).strip(), dest.counts, none)

proc readEntry(line: string; dest: var Entry): bool =
  let colon = line.rfind(": ")
  dest = newEntry(line.substr(0, colon - 1))
  result = colon > 0 and readCounts(line.substr(colon + 2), dest.counts, dest.varying)

proc entryOf*(note: string; name: string; dest: var Entry): bool =
  ## False if the run has left no note.
  result = false
  dest = newEntry(name)
  for line in note.splitLines():
    var p = Place(file: "", text: "", line: 0, counts: emptyCounts())
    if line.startsWith("  "):
      if readPlace(line, p): dest.places.add p
    elif line.len > 0:
      result = readEntry(line, dest)
      dest.name = name

# The note of a run

proc fileOf(pos: SrcPos): string =
  ## Without the folder, the tests may run from another one. `std/syncio.nim` for the library.
  let short = shortFile(pos.file)
  result = if libraryPart(pos.file) >= 0: short else: short.substr(short.rfind('/') + 1)

proc addPlace(places: var seq[Place]; ids: var Table[string, int]; p: Place) =
  ## Places with the same text are one, because the file has no line numbers.
  let key = p.file & "\n" & p.text
  let i = ids.getOrDefault(key, -1)
  if i < 0:
    ids[key] = places.len
    places.add p
  else:
    for k in Kind: places[i].counts[k] += p.counts[k]

proc weight(p: Place): int = p.counts[Bytes] + p.counts[CopiedBytes] + 16 * p.counts[Blocks]

proc byWeight(a, b: Place): int =
  result = cmp(weight(b), weight(a))
  if result == 0: result = cmp(b.counts[Steps], a.counts[Steps])
  if result == 0: result = cmp(a.file, b.file)
  if result == 0: result = cmp(a.text, b.text)

proc note*(sites: seq[(SrcPos, SiteCosts)]; calls: Calls; steps: int): string =
  ## Without the name of the program.
  var e = newEntry("run")
  var ids = initTable[string, int]()
  for site in sites:
    let costs = site[1]
    var counts = emptyCounts()
    counts[Blocks] = costs.blocks
    counts[Bytes] = costs.bytes
    counts[CopiedBytes] = costs.copied
    counts[Needless] = costs.needless
    for k in Kind: e.counts[k] += counts[k]
    var source = ""
    if libraryPart(site[0].file) < 0: discard sourceLine(site[0], source)
    addPlace e.places, ids, Place(file: fileOf(site[0]), text: printable(source.strip()), line: int(site[0].line), counts: counts)
  e.counts[Steps] = steps
  for p in calls.procs:
    if p.steps == 0: continue
    var counts = emptyCounts()
    counts[Steps] = p.steps
    addPlace e.places, ids, Place(file: fileOf(p.pos), text: (if p.name.len > 0: "proc " & printable(p.name) else: "top level"),
                                  line: int(p.pos.line), counts: counts)
  sort e.places, byWeight
  result = show(e)

# The file

proc fileFor(folder: string): string = folder.strip(leading = false, chars = {'/'}) & FileName

proc newCosts*(folder, compiler: string): Costs =
  result = Costs(path: fileFor(folder), compiler: compiler, allowed: emptyCounts(), entries: @[])
  result.allowed[Steps] = 5

const
  CompilerMark = "compiler: "
  AllowedMark = "allowed more: "

proc read*(c: var Costs): string =
  ## Returns "" or the error message.
  var text = ""
  try: text = readFile(c.path)
  except: return "no file " & c.path
  var number = 0
  for line in text.splitLines():
    inc number
    if line.len == 0 or line.startsWith("#"): continue
    var fits = false
    if line.startsWith(CompilerMark):
      c.compiler = line.substr(CompilerMark.len)
      fits = true
    elif line.startsWith(AllowedMark):
      var none: set[Kind] = {}
      c.allowed = emptyCounts()
      fits = readCounts(line.substr(AllowedMark.len), c.allowed, none, " %") and none == {}
    elif line.startsWith("  "):
      var p = Place(file: "", text: "", line: 0, counts: emptyCounts())
      fits = c.entries.len > 0 and readPlace(line, p)
      if fits: c.entries[c.entries.len - 1].places.add p
    else:
      var e = newEntry("")
      fits = readEntry(line, e)
      if fits: c.entries.add e
    if not fits: return c.path & " has an error in line " & $number
  result = ""

proc byName(a, b: Entry): int = cmp(a.name, b.name)

proc write*(c: Costs): string =
  ## Returns "" or the error message.
  var entries = c.entries
  sort entries, byName
  var text = Header & CompilerMark & c.compiler & "\n" & AllowedMark
  for k in Kind: text.add (if k > low(Kind): ", " else: "") & $k & " " & $c.allowed[k] & " %"
  text.add "\n"
  for e in entries: text.add "\n" & show(e)
  try: writeFile c.path, text
  except: return "cannot write " & c.path
  result = ""

proc find*(c: Costs; name: string): int =
  for i in 0 ..< c.entries.len:
    if c.entries[i].name == name: return i
  result = -1

proc forStore(e: Entry; old: set[Kind]): Entry =
  ## With the places that matter, without their line numbers.
  result = e
  result.varying = e.varying + old
  result.places = @[]
  var places: seq[Place] = @[]
  for p in e.places:
    var stored = p
    stored.line = 0
    for k in result.varying: stored.counts[k] = 0      # or the file changes every time
    if weight(stored) + stored.counts[Needless] + stored.counts[Steps] > 0: places.add stored
  sort places, byWeight
  var lines, procs = 0
  for p in places:
    if p.counts[Steps] > 0: inc procs else: inc lines
    if (if p.counts[Steps] > 0: procs > StoredProcs else: lines > StoredLines): continue
    result.places.add p

proc keep*(c: var Costs; e: Entry) =
  ## Replaces the entry of the same name. What was `varies` stays that, it may have been written by hand.
  let i = find(c, e.name)
  if i < 0: c.entries.add forStore(e, {})
  else: c.entries[i] = forStore(e, c.entries[i].varying)

proc keepOnly*(c: var Costs; names: seq[string]) =
  ## Drops the programs that do not exist any more.
  var left: seq[Entry] = @[]
  for e in c.entries:
    if names.find(e.name) >= 0: left.add e
  c.entries = left

proc sameCompiler*(c: Costs; compiler: string): bool = c.compiler == compiler

proc compilerOf*(c: Costs): string = c.compiler

proc setCompiler*(c: var Costs; compiler: string) = c.compiler = compiler

# The comparison

type
  Change* = object
    ## Of one program.
    old, now: Entry
    more: set[Kind]        ## above the limit
    differs: set[Kind]
    isNew: bool

proc repeats*(e: var Entry; again: Entry) =
  ## The numbers of a second run of the same program. The lower one counts where they differ.
  for k in Kind:
    if e.counts[k] != again.counts[k]:
      e.varying.incl k
      e.counts[k] = min(e.counts[k], again.counts[k])

proc compare*(c: Costs; e: Entry): Change =
  result = Change(old: newEntry(e.name), now: e, more: {}, differs: {}, isNew: true)
  let i = find(c, e.name)
  if i < 0: return
  result.isNew = false
  result.old = c.entries[i]
  for k in Kind:
    if k in result.old.varying: continue
    let old = result.old.counts[k]
    if e.counts[k] != old: result.differs.incl k
    if e.counts[k] > old + old * c.allowed[k] div 100: result.more.incl k

proc isMore*(c: Change): bool = c.more != {}

proc isLess*(c: Change; costs: Costs): bool =
  ## By more than the limit allows upwards.
  result = false
  for k in c.differs:
    let old = c.old.counts[k]
    if c.now.counts[k] < old - old * costs.allowed[k] div 100: return true

proc oldPlace(c: Change; p: Place): int =
  for i in 0 ..< c.old.places.len:
    if c.old.places[i].file == p.file and c.old.places[i].text == p.text: return i
  result = -1

proc wasLeftOut(c: Change; p: Place): bool =
  ## The place may have been there before, but the file does not have all of them.
  if c.isNew or oldPlace(c, p) >= 0: return false
  let isProc = p.counts[Steps] > 0
  var n = 0
  for q in c.old.places:
    if (q.counts[Steps] > 0) == isProc: inc n
  result = n >= (if isProc: StoredProcs else: StoredLines)

proc changedPlaces(c: Change; kinds: set[Kind]): seq[(Counts, Place)] =
  ## The old counts and the lines that explain the most of the change, at most three for each kind.
  const
    Shown = 3
    Least = 10           ## a line with less than one tenth of the change says nothing
  result = @[]
  var used: seq[int] = @[]
  for k in kinds:
    if (k == Bytes and Blocks in kinds): continue     # the same lines
    for _ in 1 .. Shown:
      var best = -1
      var most = 0
      for i in 0 ..< c.now.places.len:
        let at = oldPlace(c, c.now.places[i])
        let more = c.now.places[i].counts[k] - (if at >= 0: c.old.places[at].counts[k] else: 0)
        if more > most and used.find(i) < 0:
          best = i
          most = more
      if best < 0 or Least * most < c.now.counts[k] - c.old.counts[k]: break
      used.add best
      let at = oldPlace(c, c.now.places[best])
      result.add ((if at >= 0: c.old.places[at].counts else: emptyCounts()), c.now.places[best])

proc showChange(old, now: Counts; kinds: set[Kind]): string =
  result = ""
  for k in kinds:
    if old[k] == now[k]: continue
    if result.len > 0: result.add ", "
    result.add $k & " " & $old[k] & " -> " & $now[k]

proc text*(c: Change; kinds: set[Kind]): string =
  result = "  " & showChange(c.old.counts, c.now.counts, kinds) & "\n"
  for k in kinds * c.now.varying: result.add "  " & $k & " differs between two runs\n"
  let places = changedPlaces(c, kinds)
  var width = 0
  for pair in places: width = max(width, place(pair[1]).len)
  for pair in places:
    let at = place(pair[1])
    result.add "  " & at & repeat(' ', width - at.len) & "  " & pair[1].text & "\n" &
      repeat(' ', width + 6) & (if wasLeftOut(c, pair[1]): "was not in the file, now " & showCounts(pair[1].counts, {}, false)
                                else: showChange(pair[0], pair[1].counts, {low(Kind) .. high(Kind)})) & "\n"

proc more*(c: Change): set[Kind] = c.more
proc differs*(c: Change): set[Kind] = c.differs
proc isNew*(c: Change): bool = c.isNew

proc addJsonCounts(s: var string; old, now: Counts; kinds: set[Kind]) =
  var first = true
  for k in kinds:
    if old[k] == now[k]: continue
    s.add (if first: "\"" else: ",\"") & $k & "\":[" & $old[k] & "," & $now[k] & "]"
    first = false

proc json*(c: Change; program: string): string =
  result = "{\"kind\":\"budget\",\"program\":"
  addJson result, program
  result.add ",\"costs\":{"
  addJsonCounts result, c.old.counts, c.now.counts, c.more
  result.add "},\"places\":["
  let places = changedPlaces(c, c.more)
  for i in 0 ..< places.len:
    result.add (if i > 0: ",{\"file\":" else: "{\"file\":")
    addJson result, places[i][1].file
    result.add ",\"line\":" & $places[i][1].line & ",\"text\":"
    addJson result, places[i][1].text
    result.add ",\"costs\":{"
    addJsonCounts result, places[i][0], places[i][1].counts, {low(Kind) .. high(Kind)}
    result.add "}}"
  result.add "]}\n"
