## The table of `--costs`: what the heap blocks of each source line cost.
##
## A block belongs to the innermost line outside of the standard library, as in the reports. Counted are blocks and
## bytes and never time, so the numbers are the same in every run with the same seed and input.
##
## Copied are the bytes that `memcpy`, `memmove` and `realloc` move into a heap block, and the blocks that `=dup` and
## `=copy` of a seq fill. These two copy item by item, so their blocks are recognised by the library proc around the
## allocation. A `=copy` into a block that is large enough already is not counted. `copies.nim` tells which of these
## copies were needless. The second table has the changes of reference counts, which `refcosts.nim` collects.

import std / [syncio, tables, algorithm, strutils]
import values, messages, memory, report, refcosts

type
  Row = object
    pos: SrcPos
    costs: SiteCosts

  RefRow = object
    pos: SrcPos
    name: string           ## of a proc, "" for a line and for the top level of a module
    counts: RefCounts

proc add(a: var SiteCosts; b: SiteCosts) =
  a.blocks += b.blocks
  a.bytes += b.bytes
  a.copied += b.copied
  a.unread += b.unread
  a.needless += b.needless
  a.unknown += b.unknown
  a.kept += b.kept
  a.lastKept = max(a.lastKept, b.lastKept)

proc compareRows(a, b: Row): int =
  ## The most bytes first.
  result = cmp(b.costs.bytes, a.costs.bytes)
  if result == 0: result = cmp(b.costs.copied, a.costs.copied)
  if result == 0: result = cmp(a.pos.file, b.pos.file)
  if result == 0: result = cmp(a.pos.line, b.pos.line)

proc byLine(sites: seq[(SrcPos, SiteCosts)]): seq[Row] =
  result = @[]
  var rows = initTable[string, int]()
  for site in sites:
    let key = $site[0].line & ":" & site[0].file
    let i = rows.getOrDefault(key, -1)
    if i >= 0: add result[i].costs, site[1]
    else:
      rows[key] = result.len
      result.add Row(pos: site[0], costs: site[1])
  sort result, compareRows

proc sum(rows: seq[Row]): SiteCosts =
  result = SiteCosts(blocks: 0, bytes: 0, copied: 0, unread: 0, needless: 0, unknown: 0, kept: 0, lastKept: 0)
  for row in rows: add result, row.costs

proc column(n, width: int): string =
  let s = $n
  repeat(' ', max(width - s.len, 1)) & s

proc columns(c: SiteCosts): string =
  column(c.blocks, 10) & column(c.bytes, 13) & column(c.copied, 13) & column(c.unread, 9) & column(c.needless, 11) &
    column(c.kept, 7)

proc table(rows: seq[Row]): string =
  const Shown = 20
  result = "lengi: costs of the heap blocks by line\n" &
           "    blocks        bytes       copied   unread   needless   kept  line\n"
  for i in 0 ..< min(rows.len, Shown):
    let pos = rows[i].pos
    result.add columns(rows[i].costs)
    result.add "  " & (if pos.file.len > 0: shortFile(pos.file) & "(" & $pos.line & ")" else: "?")
    var source = ""
    if libraryPart(pos.file) < 0 and sourceLine(pos, source): result.add "  " & printable(source.strip())
    result.add '\n'
  if rows.len > Shown:
    var rest: seq[Row] = @[]
    for i in Shown ..< rows.len: rest.add rows[i]
    result.add columns(sum(rest)) & "  " & plural(rest.len, "more line") & "\n"
  var most = -1
  for i in 0 ..< rows.len:
    if rows[i].costs.kept > 0 and libraryPart(rows[i].pos.file) < 0 and
        (most < 0 or rows[i].costs.kept > rows[most].costs.kept): most = i
  let all = sum(rows)
  result.add columns(all) & "  all\n"
  if all.unknown > 0: result.add "lengi: the original of " & plural(all.unknown, "copied block") &
    " is not known, the column `needless` leaves them out\n"
  if most >= 0:
    result.add "lengi: see who keeps the last block of " & shortFile(rows[most].pos.file) & "(" & $rows[most].pos.line &
      ") with --track:" & $rows[most].costs.lastKept & "\n"

proc addCosts(s: var string; c: SiteCosts) =
  s.add "\"blocks\":" & $c.blocks & ",\"bytes\":" & $c.bytes & ",\"copied\":" & $c.copied & ",\"unread\":" & $c.unread & ",\"needless\":" & $c.needless & ",\"unknown\":" & $c.unknown & ",\"kept\":" & $c.kept & ",\"lastKept\":" & $c.lastKept

proc addCounts(s: var string; c: RefCounts) =
  s.add "\"inc\":" & $c.incs & ",\"dec\":" & $c.decs & ",\"cancel\":" & $c.cancels

proc json(rows: seq[Row]; counts: string): string =
  result = "{\"kind\":\"costs\","
  addCosts result, sum(rows)
  result.add ",\"lines\":["
  for i in 0 ..< rows.len:
    result.add (if i > 0: ",{\"file\":" else: "{\"file\":")
    addJson result, rows[i].pos.file
    result.add ",\"line\":" & $rows[i].pos.line & ","
    addCosts result, rows[i].costs
    result.add '}'
  result.add "]" & counts & "}\n"

proc add(a: var RefCounts; b: RefCounts) =
  a.incs += b.incs
  a.decs += b.decs
  a.cancels += b.cancels

proc compareRefRows(a, b: RefRow): int =
  ## The most pairs that cancel first.
  result = cmp(b.counts.cancels, a.counts.cancels)
  if result == 0: result = cmp(b.counts.incs + b.counts.decs, a.counts.incs + a.counts.decs)
  if result == 0: result = cmp(a.pos.file, b.pos.file)
  if result == 0: result = cmp(a.pos.line, b.pos.line)

proc refRowsByLine(lines: seq[(SrcPos, RefCounts)]): seq[RefRow] =
  result = @[]
  var rows = initTable[string, int]()
  for one in lines:
    let key = $one[0].line & ":" & one[0].file
    let i = rows.getOrDefault(key, -1)
    if i >= 0: add result[i].counts, one[1]
    else:
      rows[key] = result.len
      result.add RefRow(pos: one[0], name: "", counts: one[1])
  sort result, compareRefRows

proc refRowsByProc(refs: RefCosts): seq[RefRow] =
  result = @[]
  for i in 0 ..< refs.owners.len:
    if refs.owners[i].incs > 0 or refs.owners[i].decs > 0:
      result.add RefRow(pos: refs.ownerPlaces[i], name: refs.ownerNames[i], counts: refs.owners[i])
  sort result, compareRefRows

proc columns(c: RefCounts): string = column(c.incs, 10) & column(c.decs, 10) & column(c.cancels, 10)

proc place(pos: SrcPos): string =
  if pos.file.len > 0: shortFile(pos.file) & "(" & $pos.line & ")" else: "?"

proc refTable(rows: seq[RefRow]; what: string; shown: int): string =
  ## A row with a name is a proc, any other a line.
  result = "lengi: reference count changes by " & what & "\n       inc       dec    cancel  " & what & "\n"
  var rest = RefCounts(incs: 0, decs: 0, cancels: 0)
  var all = rest
  for i in 0 ..< rows.len:
    add all, rows[i].counts
    if i >= shown:
      add rest, rows[i].counts
      continue
    result.add columns(rows[i].counts) & "  "
    var source = ""
    if what == "line":
      result.add place(rows[i].pos)
      if libraryPart(rows[i].pos.file) < 0 and sourceLine(rows[i].pos, source):
        result.add "  " & printable(source.strip())
    elif rows[i].name.len > 0: result.add rows[i].name & " at " & place(rows[i].pos)
    else: result.add "top level of " & shortFile(rows[i].pos.file)
    result.add '\n'
  if rows.len > shown: result.add columns(rest) & "  " & plural(rows.len - shown, "more " & what) & "\n"
  if what == "line":
    result.add columns(all) & "  all\n"
    if all.incs > 0:
      result.add "lengi: " & $all.cancels & " of " & plural(all.incs, "increment") & " cancelled, " &
        $(all.cancels * 100 div all.incs) & " %\n"

proc compareParams(a, b: ParamRow): int =
  result = cmp(b.cancels, a.cancels)
  if result == 0: result = cmp(a.owner, b.owner)
  if result == 0: result = cmp(a.name, b.name)

proc paramLine(params: seq[ParamRow]): string =
  ## The parameters that most of the cancelled increments counted.
  const Shown = 3
  if params.len == 0: return ""
  result = "lengi: cancelled increments of a parameter:"
  for i in 0 ..< min(params.len, Shown):
    result.add (if i > 0: ", " else: " ") & $params[i].cancels & " of `" & params[i].name & "` in " &
      (if params[i].owner.len > 0: params[i].owner else: "the top level")
  if params.len > Shown: result.add ", " & plural(params.len - Shown, "more parameter")
  result.add '\n'

proc refTables(lines: seq[(SrcPos, RefCounts)]; params: seq[ParamRow]; refs: RefCosts): string =
  if refs.unknown:
    return "lengi: reference count changes are not shown for a program with a cycle collector\n"
  let rows = refRowsByLine(lines)
  if rows.len == 0: return ""
  result = refTable(rows, "line", 10) & paramLine(params) & refTable(refRowsByProc(refs), "proc", 5)

proc addRefRows(s: var string; rows: seq[RefRow]; isProc: bool) =
  for i in 0 ..< rows.len:
    s.add (if i > 0: ",{" else: "{")
    if isProc:
      s.add "\"proc\":"
      addJson s, rows[i].name
      s.add ","
    s.add "\"file\":"
    addJson s, rows[i].pos.file
    s.add ",\"line\":" & $rows[i].pos.line & ","
    addCounts s, rows[i].counts
    s.add '}'

proc refJson(lines: seq[(SrcPos, RefCounts)]; params: seq[ParamRow]; refs: RefCosts): string =
  ## The member `counts` of the object, null if the changes were not followed.
  if refs.unknown: return ",\"counts\":null"
  let rows = refRowsByLine(lines)
  var all = RefCounts(incs: 0, decs: 0, cancels: 0)
  for row in rows: add all, row.counts
  result = ",\"counts\":{"
  addCounts result, all
  result.add ",\"lines\":["
  addRefRows result, rows, false
  result.add "],\"procs\":["
  addRefRows result, refRowsByProc(refs), true
  result.add "],\"params\":["
  for i in 0 ..< params.len:
    result.add (if i > 0: ",{\"param\":" else: "{\"param\":")
    addJson result, params[i].name
    result.add ",\"proc\":"
    addJson result, params[i].owner
    result.add ",\"cancel\":" & $params[i].cancels & "}"
  result.add "]}"

proc printCosts*(sites: seq[(SrcPos, SiteCosts)]; lines: seq[(SrcPos, RefCounts)]; params: seq[ParamRow];
                 refs: RefCosts; style: Style) =
  let rows = byLine(sites)
  var sorted = params
  sort sorted, compareParams
  if style.json: writeMessage json(rows, refJson(lines, sorted, refs))
  else: writeMessage table(rows) & refTables(lines, sorted, refs)
