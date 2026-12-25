## The table of `--costs`: what the heap blocks of each source line cost.
##
## A block belongs to the innermost line outside of the standard library, as in the reports. Counted are blocks and
## bytes and never time, so the numbers are the same in every run with the same seed and input.
##
## Copied are the bytes that `memcpy`, `memmove` and `realloc` move into a heap block, and the blocks that `=dup` and
## `=copy` of a seq fill. These two copy item by item, so their blocks are recognised by the library proc around the
## allocation. A `=copy` into a block that is large enough already is not counted. `copies.nim` tells which of these
## copies were needless.

import std / [syncio, tables, algorithm, strutils]
import values, messages, memory, report

type
  Row = object
    pos: SrcPos
    costs: SiteCosts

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

proc json(rows: seq[Row]): string =
  result = "{\"kind\":\"costs\","
  addCosts result, sum(rows)
  result.add ",\"lines\":["
  for i in 0 ..< rows.len:
    result.add (if i > 0: ",{\"file\":" else: "{\"file\":")
    addJson result, rows[i].pos.file
    result.add ",\"line\":" & $rows[i].pos.line & ","
    addCosts result, rows[i].costs
    result.add '}'
  result.add "]}\n"

proc printCosts*(sites: seq[(SrcPos, SiteCosts)]; style: Style) =
  let rows = byLine(sites)
  writeMessage (if style.json: json(rows) else: table(rows))
