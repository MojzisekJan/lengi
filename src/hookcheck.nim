## The check of `--hooks`: do the hooks `=destroy`, `=wasMoved`, `=dup`, `=copy` and `=sink` of a type fit together?
##
## When the program destroys a value, its hooks run in several orders that the language allows. Each order has a process
## of its own, so nothing is left of it. This module knows the types and the orders, `hookruns.nim` runs them.

import std / [tables, strutils]
import platform, values, code, modules, layout, symbols, cnames, inputs, hooks, messages, report

type
  Var* = enum
    VarX = "x", VarA = "a", VarB = "b"    ## the value of the program and two new variables

  HookCall* = object
    ## `op(dest, src)`. `dest` of `=dup` gets the result.
    op*: HookOp
    dest*, src*: Var

  HookAnswer* = object
    ## What the processes tell each other: the heap blocks that `=destroy` alone frees.
    count*: int
    freed*: array[1000, int]
    reasonLen*: int
    reason*: array[200, char]

  HookTest* = object
    ## The state of the running test.
    runs*: bool             ## one runs now
    failed*: bool           ## the error of the program is from a test
    shared*: unchecked ptr HookAnswer
    closed*: seq[uint64]    ## the file descriptors that the hooks closed
    depth*: int             ## the number of frames around the hooks
    order*, step*: string   ## all calls, and the one that runs
    blamed*: int32          ## the hook with the mistake if no instruction failed, its number

const
  MaxTests* = 12        ## values of one type
  MaxUseful* = 3

proc step(op: HookOp; dest: Var; src = VarX): HookCall = HookCall(op: op, dest: dest, src: src)

proc copied(t: HookedType; dest: Var): seq[HookCall] =
  ## The variable gets a value of its own.
  if t.hooks[DupOp] >= 0'i32: @[step(DupOp, dest)]
  else: @[step(WasMovedOp, dest), step(CopyOp, dest)]

proc orders*(t: HookedType): seq[seq[HookCall]] =
  ## A simple order comes before one that needs the same hooks and one more, so the first that fails tells the most.
  ## `=wasMoved` makes an empty variable of one that has the bytes of `x`.
  result = @[@[step(WasMovedOp, VarA), step(DestroyOp, VarA), step(DestroyOp, VarX)]]
  if t.hooks[DupOp] >= 0'i32:
    result.add @[step(DupOp, VarA), step(DestroyOp, VarA), step(DestroyOp, VarX)]
    result.add @[step(DupOp, VarA), step(DestroyOp, VarX), step(DestroyOp, VarA)]
    result.add @[step(WasMovedOp, VarB), step(DupOp, VarA, VarB), step(DestroyOp, VarA), step(DestroyOp, VarB),
                step(DestroyOp, VarX)]
  if t.hooks[CopyOp] >= 0'i32:
    result.add @[step(WasMovedOp, VarA), step(CopyOp, VarA), step(DestroyOp, VarA), step(DestroyOp, VarX)]
    result.add @[step(WasMovedOp, VarA), step(CopyOp, VarA), step(DestroyOp, VarX), step(DestroyOp, VarA)]
    result.add @[step(CopyOp, VarX), step(DestroyOp, VarX)]
    result.add copied(t, VarA) & @[step(CopyOp, VarA), step(DestroyOp, VarX), step(DestroyOp, VarA)]
    result.add copied(t, VarA) & @[step(WasMovedOp, VarB), step(CopyOp, VarA, VarB), step(DestroyOp, VarA),
                                      step(DestroyOp, VarB), step(DestroyOp, VarX)]
  if t.hooks[SinkOp] >= 0'i32:
    let moved = @[step(SinkOp, VarA), step(WasMovedOp, VarX), step(DestroyOp, VarX), step(DestroyOp, VarA)]
    result.add @[step(WasMovedOp, VarA)] & moved
    if t.hooks[DupOp] >= 0'i32 or t.hooks[CopyOp] >= 0'i32: result.add copied(t, VarA) & moved

proc text*(s: HookCall): string =
  case s.op
  of DestroyOp, WasMovedOp: $s.op & "(" & $s.dest & ")"
  of DupOp: $s.dest & " = =dup(" & $s.src & ")"
  of CopyOp, SinkOp: $s.op & "(" & $s.dest & ", " & $s.src & ")"

proc text*(order: seq[HookCall]): string =
  result = ""
  for s in order:
    if result.len > 0: result.add ", "
    result.add text(s)

proc hookedType(m: Machine; decl: Cursor): SymId =
  ## The object type of the first parameter, `T` or `var T`.
  result = NoSymId
  var n = decl
  let d = takeProcDecl(n)
  if d.params.kind != TagLit: return
  var p = sub(d.params)
  if not p.hasMore: return
  var t = takeParamDecl(p).typ
  if t.kind == TagLit and t.typeKind == PtrT: t = sub(t)
  if t.kind == Symbol: result = symId(t, m.prog.pool)

proc opOf(name: string): int =
  ## Of `=dup`, or of `=dup_KEY` that the compiler has made. -1 for any other proc.
  result = -1
  for op in HookOp:
    if name == $op or name.len > ($op).len and name[($op).len] == '_' and name.substr(0, ($op).len - 1) == $op:
      return ord(op)

proc findHooks(m: Machine) =
  m.hookChecks.known = true
  for s in hookSyms(m.prog):
    let op = opOf(symName(m.prog, s))
    if op < 0: continue
    let t = hookedType(m, findDecl(m.prog, s))
    if t == NoSymId: continue
    var hooks = m.hookChecks.hooks.getOrDefault(t, [NoSymId, NoSymId, NoSymId, NoSymId, NoSymId])
    hooks[HookOp(op)] = s
    m.hookChecks.hooks[t] = hooks

proc hasRtti(m: Machine; t: SymId): bool =
  ## A value of such a type can be a part of a larger object, and its hooks look there.
  result = false
  let ty = findDecl(m.prog, t)
  if cursorIsNil(ty) or ty.stmtKind != TypeS: return true
  let body = asTypeDecl(ty).body
  if body.typeKind != ObjectT: return true
  let base = sub(body)
  if base.kind == Symbol: return true
  for f in objectFields(m.layout, body):
    if m.prog.pool.symString(f.sym).startsWith("vt.00"): return true

proc typeToCheck*(m: Machine; p: Proc): int =
  ## The index in `types` if `p` is a `=destroy` that the program itself has, else -1.
  result = -1
  if not m.hookChecks.on or p.name != "=destroy" or p.sig.params.len != 1: return
  if libraryPart(posOf(m.prog, p.decl).file) >= 0: return
  let t = hookedType(m, p.decl)
  if t == NoSymId or libraryPart(posOf(m.prog, findDecl(m.prog, t)).file) >= 0: return
  if not m.hookChecks.known: findHooks m
  let syms = m.hookChecks.hooks.getOrDefault(t, [NoSymId, NoSymId, NoSymId, NoSymId, NoSymId])
  let info = typeInfo(m.layout, asTypeDecl(findDecl(m.prog, t)).body)
  var h = HookedType(name: symName(m.prog, t), size: info.size, align: info.align,
                     hooks: [-1'i32, -1'i32, -1'i32, -1'i32, -1'i32], seen: 0, next: 1, tests: 0,
                     useful: 0, skipped: "")
  for op in HookOp:
    if syms[op] != NoSymId:
      let id = procId(m, syms[op])
      var decl = m.procs[id].decl
      if takeProcDecl(decl).body.kind != DotToken: h.hooks[op] = id      # a hook with `{.error.}` has no body
  if hasRtti(m, t): h.skipped = "it can be inherited from"
  elif h.hooks[WasMovedOp] < 0'i32: h.skipped = "no =wasMoved that can be called was found"
  result = m.hookChecks.types.len
  m.hookChecks.types.add h

proc wantsTest*(t: var HookedType): bool =
  ## The values number 1, 2, 4, 8 and so on, until enough of them had something to free.
  inc t.seen
  result = t.seen == t.next and t.tests < MaxTests and t.useful < MaxUseful and t.hooks[WasMovedOp] >= 0'i32
  if result:
    t.next = 2 * t.seen
    inc t.tests

proc hostMmap(address: nil pointer; size: uint; prot, flags, fd: int32; offset: int): nil pointer {.
  importc: "mmap", header: "<sys/mman.h>".}

proc sharedPages*(): unchecked ptr HookAnswer =
  const
    ReadWrite = 3'i32
    SharedAnonymous = int32(MapAnonymous or 1)
  let p = hostMmap(nil, uint(sizeof(HookAnswer)), ReadWrite, SharedAnonymous, -1'i32, 0)
  result = if cast[int](p) == -1: nil else: cast[unchecked ptr HookAnswer](p)

proc isHarmless*(id: int32): bool =
  ## Hooks may call these C functions in a test. All others can change something outside of the process.
  isPrivate(id) and CFn(id) notin {FnPthreadCreate, FnPthreadJoin, FnPthreadDetach}

proc showsWrongHook*(k: ErrorKind): bool =
  ## Other errors say more about the test than about the hooks: a limit was reached, or a lock is taken.
  k in {NullAccess, InvalidPointer, UseAfterFree, OutOfBounds, UninitUse, InvalidValue, DoubleFree, InvalidFree,
        BrokenHook}

proc setReason*(s: var HookAnswer; text: string) =
  s.reasonLen = min(text.len, s.reason.len)
  for i in 0 ..< s.reasonLen: s.reason[i] = text[i]

proc reasonOf*(s: HookAnswer): string =
  result = ""
  for i in 0 ..< s.reasonLen: result.add s.reason[i]

proc printTested*(c: HookChecks; style: Style) =
  ## At the end of the run.
  var values = 0
  var some = 0
  var notes = ""
  var empty = ""
  for t in c.types:
    if t.tests > 0:
      inc some
      values += t.tests
    if t.skipped.len > 0:
      notes.add "lengi: the hooks of " & t.name & " were not tested completely: " & printable(t.skipped) & "\n"
    elif t.useful == 0 and not (", " & empty & ", ").contains(", " & t.name & ", "):
      if empty.len > 0: empty.add ", "
      empty.add t.name
  if empty.len > 0: notes.add "lengi: no tested value of " & empty & " had a heap block or a file to release\n"
  if not style.json:
    writeMessage "lengi: tested the hooks of " & plural(some, "type") & " with " & plural(values, "value") & "\n" &
      notes
    return
  var s = "{\"note\":\"hooks\",\"types\":["
  for i in 0 ..< c.types.len:
    s.add (if i > 0: ",{\"type\":" else: "{\"type\":")
    addJson s, c.types[i].name
    s.add ",\"tests\":" & $c.types[i].tests & ",\"useful\":" & $c.types[i].useful & ",\"skipped\":"
    addJson s, c.types[i].skipped
    s.add '}'
  writeMessage s & "]}\n"
