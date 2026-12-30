## Finds the hook that a source line belongs to. Hooks are often inlined, then only the position of an instruction tells
## where it comes from.

import std / [syncio, tables, strutils, files, paths]
import values, modules

type
  Hook* = enum
    NoHook, CopyHook, DestroyHook

  HookMap* = object
    ## For the files that were asked for.
    index: Table[string, int]
    files: seq[seq[Hook]]     ## by line

  HookOp* = enum
    DestroyOp = "=destroy", WasMovedOp = "=wasMoved", DupOp = "=dup", CopyOp = "=copy", SinkOp = "=sink"

  HookedType* = object
    name*: string
    size*, align*: int
    hooks*: array[HookOp, int32]    ## the numbers of the procs, -1 without one
    seen*, next*: int               ## values that were destroyed, and the number of the next one to test
    tests*, useful*: int            ## tested values, and those that had a heap block or a file to release
    skipped*: string                ## why an order did not run to its end

  HookChecks* = object
    ## For `--hooks`, see hookcheck.nim.
    on*: bool
    types*: seq[HookedType]
    known*: bool
    hooks*: Table[SymId, array[HookOp, SymId]]    ## by type

proc initHookMap*(): HookMap = HookMap(index: initTable[string, int](), files: @[])

proc initHookChecks*(): HookChecks =
  HookChecks(on: false, types: @[], known: false, hooks: initTable[SymId, array[HookOp, SymId]]())

proc hookOf(line: string): Hook =
  ## Of the first line of a proc.
  if line.find("`=dup`") > 0 or line.find("`=copy`") > 0 or line.find(" copyImpl[") > 0: CopyHook
  elif line.find("`=destroy`") > 0: DestroyHook
  else: NoHook

proc hooksOf(file: string): seq[Hook] =
  ## The first line is 1.
  result = @[NoHook]
  var text = ""
  if not fileExists(path(file)): return
  try: text = readFile(file)
  except: return
  var hook = NoHook
  for line in text.split('\n'):
    if line.len > 0 and line[0] in {'a'..'z'}: hook = hookOf(line)
    result.add hook

proc hookAt*(m: var HookMap; pos: SrcPos): Hook =
  if pos.file.len == 0: return NoHook
  var i = m.index.getOrDefault(pos.file, -1)
  if i < 0:
    i = m.files.len
    m.index[pos.file] = i
    m.files.add hooksOf(pos.file)
  let line = int(pos.line)
  result = if line >= 0 and line < m.files[i].len: m.files[i][line] else: NoHook
