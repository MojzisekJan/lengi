## Routines and the whole program.
import std / strutils
import world, prelude, exprs, stmts, kernels, extras

proc newRoutine(name: string; ret: int): Routine =
  Routine(name: name, params: @[], ret: ret, pure: false, raising: false, globals: false, recursive: false,
          expands: false, passive: false, iter: NoIter, rounds: 0, yieldCount: 0, cost: 0)

proc noteLocals(g: Gen) =
  for i in 0 ..< g.vars.len:
    let v = g.vars[i]
    if not v.global and v.root == i and g.chance(60): g.note v.ty, v.text

proc params(g: Gen; r: var Routine): string =
  result = ""
  if r.recursive: r.params.add Param(name: "level", ty: 0, mode: ByValue)
  for i in 0 ..< 1 + g.rnd(3):
    let mode = if r.pure: (if g.chance(25): BySink else: ByValue)
               elif g.chance(45): ByVar elif g.chance(40): BySink else: ByValue
    r.params.add Param(name: "a" & $i, ty: g.anyType, mode: mode)
  for i in 0 ..< r.params.len:
    let p = r.params[i]
    if i > 0: result.add "; "
    let mode = if p.mode == ByVar: "var " elif p.mode == BySink: "sink " else: ""
    result.add p.name & ": " & mode & g.spell(p.ty)

proc again(g: Gen; r: Routine): string =
  ## The recursive call. A `var` parameter is passed on.
  result = r.name & "(level - 1"
  let mark = g.avoid.len
  for i in 1 ..< r.params.len:
    if r.params[i].mode == ByVar: g.avoid.add g.vars.len - r.params.len - ord(r.ret != NoType) + i
  for i in 1 ..< r.params.len:
    result.add ", "
    if r.params[i].mode == ByVar: result.add r.params[i].name
    else:
      g.avoidRefs = not g.isScalar(r.params[i].ty)
      result.add g.sunk(r.params[i].ty, 1)
      g.avoidRefs = false
  g.avoid.shrink mark
  result.add ")"

proc start(g: Gen; globals: int; r: Routine) =
  g.vars.shrink globals
  g.closures = @[]
  g.cost = 1
  g.times = 1
  g.depth = 0
  g.ret = r.ret
  g.pure = r.pure
  g.canRaise = r.raising
  g.canReturn = true
  g.inLoop = false
  g.usesGlobals = r.globals
  g.yields = if r.iter == NoIter: NoType else: r.ret
  g.iter = r.iter
  g.passive = r.passive
  g.rounds = 0
  g.copies = 1
  g.yieldCount = 0

proc iteratorRoutine(g: Gen; globals: int) =
  var r = newRoutine(g.fresh("f"), g.anyType)
  r.iter = InlineIter
  if g.has("closure") and g.chance(50): r.iter = ClosureIter
  elif g.has("passive") and g.chance(40): r.passive = true
  var params = ""
  for i in 0 ..< 1 + g.rnd(2):
    r.params.add Param(name: "a" & $i, ty: g.anyType, mode: ByValue)
    params.add (if i > 0: "; " else: "") & r.params[i].name & ": " & g.spell(r.params[i].ty)
  g.start globals, r
  g.canReturn = false
  g.emit ""
  if r.iter == InlineIter:
    g.emit "iterator " & r.name & "*(" & params & "): " & g.spell(r.ret) & " {.sideEffect" &
           (if r.passive: ", passive.} =" else: ".} =")
  else:
    let kind = "iterator (): " & g.spell(r.ret)
    g.emit "proc " & r.name & "*(" & params & "): " & kind & " {.closure.} ="
    inc g.indent
    g.emit "return " & kind & " {.closure, sideEffect.} ="
  inc g.indent
  for i in 0 ..< r.params.len: g.addVar(r.params[i].name, r.params[i].ty, false)
  g.stmts 1 + g.rnd(3)
  for i in 0 .. g.rnd(3):
    g.yieldStmt
    g.stmts 1 + g.rnd(2)
  g.yieldStmt
  g.indent = 0
  r.cost = g.cost
  r.rounds = max(g.rounds, 1)
  r.yieldCount = if r.passive: 1 else: g.yieldCount        # only an inline iterator copies the loop body
  g.routines.add r

proc templateRoutine(g: Gen; globals: int) =
  ## Its arguments are evaluated as often as the body names them.
  var r = newRoutine(g.fresh("f"), g.anyType)
  r.pure = true
  r.expands = true
  for i in 0 .. g.rnd(3): r.params.add Param(name: "a" & $i, ty: g.anyType, mode: ByValue)
  g.start globals, r
  var params = ""
  for i in 0 ..< r.params.len:
    let p = r.params[i]
    let untyped = g.chance(50) and (g.isScalar(p.ty) or g.kind(p.ty) == StrT)
    params.add (if i > 0: "; " else: "") & p.name & ": " & (if untyped: "untyped" else: g.spell(p.ty))
    g.addVar(p.name, p.ty, false)
  g.emit "\ntemplate " & r.name & "*(" & params & "): " & g.spell(r.ret) & " = " & g.expr(r.ret, 2)
  r.cost = 3 * g.cost
  g.routines.add r

proc routine(g: Gen; globals: int) =
  let pure = g.chance(40)
  var r = newRoutine(g.fresh("f"), g.anyType)
  r.pure = pure
  r.recursive = g.chance(20)
  if not pure:
    r.raising = g.chance(25) and g.has("raise")
    r.globals = g.chance(35)
    if g.chance(25): r.ret = NoType
  r.passive = g.has("passive") and g.chance(25)
  let params = g.params(r)
  g.start globals, r
  let pragmas = [" {.noinline.}", " {.inline.}", ""]
  var pragma = pragmas[g.rnd(3)]
  if r.passive: pragma = " {.passive.}"
  if r.raising: pragma = if pragma.len == 0: " {.raises.}" else: pragma.replace(".}", ", raises.}")
  g.emit ""
  g.emit "proc " & r.name & "*(" & params & ")" & (if r.ret == NoType: "" else: ": " & g.spell(r.ret)) & pragma & " ="
  inc g.indent
  for i in 0 ..< r.params.len:
    g.addVar(r.params[i].name, r.params[i].ty, r.params[i].mode == ByVar)
  if r.ret != NoType:
    g.emit "result = " & g.expr(r.ret, 2)
    g.addVar("result", r.ret, true)
  if r.recursive: g.emit "if level <= 0: return"
  let known = g.vars.len
  g.stmts 2 + g.rnd(g.size)
  if r.recursive:
    g.vars.shrink known
    g.emit (if r.ret == NoType: "" else: "result = ") & g.again(r)
  if not pure: g.noteLocals
  dec g.indent
  r.cost = g.cost * (if r.recursive: 4 else: 1)
  g.routines.add r

proc hasHook(g: Gen; t: int): bool =
  let ty = g.types[t]
  result = ty.kind == HookT
  if ty.kind == OwnT: result = true
  if ty.kind in {ArrT, SeqT, TabT, DistT} or (ty.kind == RefT and ty.n > 0): result = g.hasHook(ty.el)
  for i in 0 ..< ty.fields.len:
    if g.hasHook(ty.fields[i].ty): result = true

proc globalVars(g: Gen): int =
  ## No hooked objects in them, so that `live` must be 0 at the end.
  for i in 0 ..< 1 + g.rnd(4):
    let t = g.anyType
    if not g.hasHook(t):
      let name = g.fresh("g")
      g.emit "var " & name & "* {.used.}: " & g.spell(t) & " = " & g.construct(t, 1)
      g.vars[g.addVar(name, t, true)].global = true
  result = g.vars.len

proc mainProc(g: Gen; globals: int) =
  var main = newRoutine("main", NoType)
  main.globals = true
  g.start globals, main
  g.emit "\nproc main ="
  inc g.indent
  g.stmts 6 + 2 * g.size
  g.noteLocals
  g.indent = 0
  g.emit "\nmain()"
  for i in 0 ..< g.kernels: g.emit "note(" & $(9000 + i) & ", run" & $i & "())"
  for i in 0 ..< globals: g.note g.vars[i].ty, g.vars[i].text
  g.emit "echo \"sum \", sum, \" order \", order, \" live \", live"

type Program* = object
  ## Together one program, or three modules after `modules`.
  base*, routines*, main*: string

proc newGen(seed: uint64; size: int; without: seq[string]): Gen =
  Gen(r: initRng(seed), types: @[], vars: @[], routines: @[], closures: @[], outp: "", indent: 0, names: 0,
      size: size, cost: 0, times: 1, ret: NoType, pure: false, canRaise: false, canReturn: false,
      inLoop: false, usesGlobals: false, depth: 0, yields: NoType, rounds: 0, copies: 1,
      yieldCount: 0, kernels: 0, iter: NoIter, passive: false, without: without,
      avoid: @[], avoidRefs: false, sinking: false)

proc generate*(seed: uint64; size: int; without: seq[string]): Program =
  let g = newGen(seed, size, without)
  g.chooseTypes
  let head = g.prelude
  let globals = g.globalVars
  let first = g.outp.len
  for i in 0 ..< 3 + size div 2:
    if g.has("iterator") and g.chance(25): g.iteratorRoutine globals
    elif g.has("template") and g.chance(20): g.templateRoutine globals
    else: g.routine globals
  if g.has("kernel"):
    for i in 0 ..< 2 + size div 2: g.kernelRoutine
  if g.has("library"):
    for i in 0 ..< 2 + size div 3: g.extraRoutine
  let second = g.outp.len
  g.mainProc globals
  result = Program(base: head & "\n" & g.outp.substr(0, first - 1),
                   routines: g.outp.substr(first, second - 1), main: g.outp.substr(second))

proc joined*(p: Program): string = Imports & "\n" & p.base & p.routines & p.main

proc modules*(p: Program): Program =
  ## The files base.nim, routines.nim and the main file.
  Program(base: Imports & "\n" & p.base, routines: Imports & "import base\n" & p.routines,
          main: Imports & "import base, routines\n" & p.main)
