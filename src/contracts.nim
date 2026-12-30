## The contracts that `--contracts` tests. `keepcontracts.nim` writes the tests into the program and a list of them into
## files, this module reads the list. When a clause is false, the program calls a proc without a body. lengi stops there and
## finds the clause by the name of this proc.

import std / [syncio, tables, strutils, dirs, paths, files]
import "../compiler/src/lib" / symparser
import platform, values, messages, report, faults

const
  Separator* = "\t"
  MaxChanges = 4096
  ListEnding* = ".contracts"
  BrokenName* = "lengiBroken`"
  ChangeName* = "lengiChange`"
  DiffersName* = "lengiDiffers`"

type
  Contract* = object
    kind*: string            ## `requires`, `ensures`, `assume`, `assert`, `invariant`, or `skipped`: it is not tested
    owner*: string           ## the routine, "" for a statement
    text*: string            ## as in the source
    pos*: SrcPos
    values*: seq[string]     ## the names of the values that the proc gets
    reason*: string          ## why it is not tested

  Change* = object
    ## A wrong result that `--weak-contracts` tries.
    owner*, what*: string
    pos*: SrcPos

  Marks = object
    ## Of each change, in memory that the runs share.
    reached, differed: array[MaxChanges, bool]

  WrongResult* = object
    ## What a run of `--weak-contracts` does.
    chosen*: int               ## the change, -1: none
    marks: unchecked ptr Marks

  Role* = enum
    ## Of a proc that `keepcontracts.nim` has written.
    NoRole, IsBroken, IsChosen, IsCompared

  Contracts* = object
    on*: bool
    list*: Table[string, Contract]     ## by the symbol of the proc
    testers: Table[string, bool]       ## the procs that test, and if they were called
    skipped*: seq[Contract]
    changes*: seq[Change]
    numbers: Table[string, int]        ## of the changes, by the end of the symbol. Instances of a proc share them
    trial*: WrongResult

proc noWrongResult*(): WrongResult = WrongResult(chosen: -1, marks: nil)

proc startTrials*(t: var WrongResult): bool =
  ## Before the first run. False if there is no memory for it.
  let p = sharedMemory(sizeof(Marks))
  result = p != nil
  if result: t.marks = cast[unchecked ptr Marks](p)

proc isReached*(t: WrongResult; change: int): bool = t.marks.reached[change]
proc hasDiffered*(t: WrongResult; change: int): bool = t.marks.differed[change]

proc noteDifferent*(c: Contracts) =
  ## The chosen change has given another value than the program.
  if c.trial.marks != nil and c.trial.chosen >= 0: c.trial.marks.differed[c.trial.chosen] = true

proc derived*(symbol, what: string): string =
  ## The name for another version of the routine, made as the compiler does it.
  let dot = symbol.rfind('.')
  result = derivedName(symbol.substr(0, dot - 1), what) & symbol.substr(dot)

proc initContracts*(): Contracts =
  Contracts(on: false, list: initTable[string, Contract](), testers: initTable[string, bool](), skipped: @[],
            changes: @[], numbers: initTable[string, int](), trial: noWrongResult())

proc numberIn(s: string): int32 =
  try: result = int32(parseInt(s))
  except: result = 0'i32

proc addContracts(c: var Contracts; text: string) =
  for line in splitLines(text):
    let parts = line.split('\t')
    if parts.len == 2: c.testers[parts[1]] = false
    if parts.len < 7: continue
    var one = Contract(kind: parts[0], owner: parts[2], text: parts[3],
                       pos: SrcPos(file: parts[4], line: numberIn(parts[5]), col: numberIn(parts[6])),
                       values: @[], reason: parts[1])
    for i in 7 ..< parts.len: one.values.add parts[i]
    if one.kind == "skipped": c.skipped.add one
    elif one.kind == "change":
      let change = Change(owner: one.owner, what: one.values[0], pos: one.pos)
      var at = 0
      while at < c.changes.len and c.changes[at] != change: inc at
      if at == c.changes.len:
        if at == MaxChanges: continue
        c.changes.add change
      c.numbers[parts[1].substr(ChangeName.len)] = at
    else: c.list[parts[1]] = one

proc readContracts*(folder: string): Contracts =
  ## Of all modules in the folder.
  result = initContracts()
  result.on = true
  try:
    for kind, file in walkDir(path(folder)):
      if kind == pcFile and ($file).endsWith(ListEnding) and fileExists(file): addContracts result, readFile($file)
  except: discard

proc forgetContracts*(folder, version: string) =
  ## Before the compiler runs: it makes the files again that another version of lengi has changed.
  try:
    for kind, file in walkDir(path(folder)):
      let name = $file
      if kind != pcFile or not name.endsWith(ListEnding) or readFile(name).startsWith(version & "\n"): continue
      discard tryRemoveFile(path(name.substr(0, name.len - ListEnding.len - 1) & ".s.nif"))
      discard tryRemoveFile(file)
  except: discard

proc hasContracts*(folder: string): bool =
  ## If the program was compiled for `--contracts`.
  result = false
  try:
    for kind, file in walkDir(path(folder)):
      if kind == pcFile and ($file).endsWith(ListEnding): return true
  except: discard

proc noteContract*(c: var Contracts; symbol: string): Role =
  ## When the code of a proc is made.
  if c.testers.hasKey(symbol): c.testers[symbol] = true
  if c.list.hasKey(symbol): return IsBroken
  result = NoRole
  if symbol.startsWith(DiffersName): return IsCompared
  if symbol.startsWith(ChangeName):
    let number = c.numbers.getOrDefault(symbol.substr(ChangeName.len), -1)
    if number >= 0 and c.trial.marks != nil: c.trial.marks.reached[number] = true
    if number >= 0 and number == c.trial.chosen: result = IsChosen

proc contractOf*(c: Contracts; symbol: string): Contract = c.list.getOrDefault(symbol, default(Contract))

proc isTester*(c: Contracts; symbol: string): bool = c.testers.hasKey(symbol)

proc message*(c: Contract): string =
  if c.owner.len == 0: "this " & c.kind & " is false: " & c.text
  elif c.kind == "requires": "the call of " & c.owner & " breaks its requires: " & c.text
  else: c.owner & " breaks its " & c.kind & ": " & c.text

type
  Weak* = object
    ## What the runs of `--weak-contracts` have found.
    missed*: seq[Change]           ## the wrong results that nothing noticed, those of a proc together
    byEnsures*, byFailure*: int    ## the others
    same*: int                     ## of these the program gives the same results
    left*: int                     ## not tried

proc printWeak*(w: Weak; style: Style) =
  let tried = w.missed.len + w.byEnsures + w.byFailure + w.same
  if style.json:
    var s = "{\"note\":\"weak-contracts\",\"missed\":["
    for i in 0 ..< w.missed.len:
      s.add (if i > 0: ",{\"proc\":" else: "{\"proc\":")
      addJson s, w.missed[i].owner
      s.add ",\"result\":"
      addJson s, w.missed[i].what
      s.add ",\"file\":"
      addJson s, w.missed[i].pos.file
      s.add ",\"line\":" & $w.missed[i].pos.line & "}"
    writeMessage s & "],\"tried\":" & $tried & ",\"ensures\":" & $w.byEnsures & ",\"failed\":" & $w.byFailure &
      ",\"same\":" & $w.same & ",\"left\":" & $w.left & "}\n"
    return
  var s = ""
  if w.missed.len > 0: s = "lengi: no `ensures` and no later error noticed these wrong results:\n"
  for i in 0 ..< w.missed.len:
    let one = w.missed[i]
    if i > 0 and w.missed[i-1].pos == one.pos: s.add ", " & printable(one.what)
    else:
      if i > 0: s.add "\n"
      s.add "  " & printable(one.owner) & " at " & show(one.pos) & ": " & printable(one.what)
  if w.missed.len > 0: s.add "\n"
  s.add "lengi: tried " & plural(tried, "wrong result") & ": " & $w.byEnsures & " noticed by `ensures`, " &
      $w.byFailure &
    " by a later error, " & $w.missed.len & " not noticed, " & $w.same & " without a difference"
  if w.left > 0: s.add ". " & $w.left & " more were not tried, see --runs and --time"
  writeMessage s & "\n"

proc printContracts*(c: Contracts; style: Style) =
  ## At the end of the run.
  var ran = 0
  for symbol, isUsed in pairs(c.testers): ran += ord(isUsed)
  if style.json:
    var s = "{\"note\":\"contracts\",\"procs\":" & $ran & ",\"skipped\":["
    for i in 0 ..< c.skipped.len:
      s.add (if i > 0: ",{\"file\":" else: "{\"file\":")
      addJson s, c.skipped[i].pos.file
      s.add ",\"line\":" & $c.skipped[i].pos.line & ",\"reason\":"
      addJson s, c.skipped[i].reason
      s.add '}'
    writeMessage s & "]}\n"
    return
  var s = "lengi: tested the contracts of " & plural(ran, "proc") & "\n"
  for one in c.skipped:
    s.add "lengi: not tested, " & one.reason & ": " & printable(one.text) & " at " & show(one.pos) & "\n"
  writeMessage s
