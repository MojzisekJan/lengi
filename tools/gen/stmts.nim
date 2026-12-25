## Statements.
import std / strutils
import world, decls, access, inherit, exprs

type
  Scope = object
    vars, closures: int

  Exits = object            ## how control may leave the statements that are being written
    inLoop, canRaise, canReturn: bool
    yields: int

proc stmts*(g: Gen; count: int)

proc enter(g: Gen): Scope =
  inc g.indent
  result = Scope(vars: g.vars.len, closures: g.closures.len)

proc leave(g: Gen; s: Scope) =
  while g.vars.len > s.vars: discard g.vars.pop
  while g.closures.len > s.closures: discard g.closures.pop
  dec g.indent

proc body(g: Gen; count: int) =
  let s = g.enter
  g.stmts count
  g.leave s

proc closeExits(g: Gen): Exits =
  ## Nothing may jump out of the next statements. Returns the old state for `reopen`.
  result = Exits(inLoop: g.inLoop, canRaise: g.canRaise, canReturn: g.canReturn, yields: g.yields)
  g.inLoop = false
  g.canRaise = false
  g.canReturn = false
  g.yields = NoType

proc reopen(g: Gen; e: Exits) =
  g.inLoop = e.inLoop
  g.canRaise = e.canRaise
  g.canReturn = e.canReturn
  g.yields = e.yields

proc freeze(g: Gen; v: int; f: Frozen): Frozen =
  ## Returns the old state for `thaw`.
  result = g.vars[v].frozen
  if f > result: g.vars[v].frozen = f

proc thaw(g: Gen; v: int; f: Frozen) = g.vars[v].frozen = f

proc small(g: Gen; t: int): string = g.expr(t, 1 + g.rnd(2))
proc cond(g: Gen): string = g.expr(9, 2)

proc declareVar*(g: Gen; prefix, value: string; t: int; mutable: bool): int {.discardable.} =
  let name = g.fresh(prefix)
  g.emit (if mutable: "var " else: "let ") & name & " {.used.}: " & g.spell(t) & " = " & value
  result = g.addVar(name, t, mutable)
  g.vars[result].capturable = mutable

proc anyType*(g: Gen): int =
  ## Prefers the types that own something.
  result = g.rnd(g.types.len)
  if g.isScalar(result): result = g.rnd(g.types.len)

proc note*(g: Gen; t: int; text: string) =
  inc g.names
  g.emit "note(" & $g.names & ", ck(" & text & "))"
  g.cost = g.cost + g.times * 3

proc randomLoc(g: Gen; kinds: set[TyKind]; dest: var Loc; forWrite: bool): bool =
  var found: seq[Loc] = @[]
  let all = g.locs
  for i in 0 ..< all.len:
    if g.kind(all[i].ty) in kinds and (not forWrite or g.writable(all[i])): found.add all[i]
  result = found.len > 0
  if result: dest = found[g.rnd(found.len)]

proc ownerOf(g: Gen; l: Loc): int = g.vars[l.root].owner

# ---- simple statements

proc declStmt(g: Gen) =
  let t = g.anyType
  g.declareVar("v", g.expr(t, 2), t, g.chance(75))

proc valueStmt(g: Gen) =
  ## A new variable whose value is a `case` or a `try`.
  let t = g.anyType
  let e = 11
  let tries = g.canRaise or g.chance(50)
  let name = g.fresh("v")
  let head = "let " & name & " {.used.}: " & g.spell(t) & " = "
  let old = g.canRaise
  if tries:
    if not g.has("raise"): return
    g.canRaise = true
    let value = g.expr(t, 2)
    g.canRaise = old
    if value.find("check(") < 0: g.emit head & value
    else: g.emit head & "try: " & value & " except: " & g.expr(t, 1)
  else:
    let chosen = g.vars[g.declareVar("v", g.expr(e, 1), e, false)].text
    g.emit head & "case " & chosen
    inc g.indent
    g.emit "of " & g.value(e, 0) & ": " & g.expr(t, 2)
    g.emit "else: " & g.expr(t, 2)
    dec g.indent
  g.addVar(name, t, false)

proc unpackStmt(g: Gen) =
  var tuples: seq[int] = @[]
  for i in 0 ..< g.types.len:
    if g.kind(i) == TupT: tuples.add i
  if tuples.len == 0: return
  let t = tuples[g.rnd(tuples.len)]
  let (a, b) = (g.fresh("v"), g.fresh("v"))
  let mutable = g.chance(50)
  g.emit (if mutable: "var (" else: "let (") & a & " {.used.}, " & b & " {.used.}) = " & g.expr(t, 2)
  g.addVar(a, g.types[t].fields[0].ty, mutable)
  g.addVar(b, g.types[t].fields[1].ty, mutable)

proc store(g: Gen; l: Loc; value: string; hidden = false) =
  ## An assignment. `hidden`: the value may read the target in a way that the compiler does not see. It gets that wrong
  ## for every type with hooks (findings/assign-call-reads-target.nim), so there the value goes through a new variable.
  if (hidden or value.find("[]") >= 0) and l.derefs == 0 and not g.isScalar(l.ty) and g.has("workaround"):
    let v = g.declareVar("v", value, l.ty, false)
    g.emit g.edited(l) & " = " & g.vars[v].text
  else: g.emit l.text & " = " & value

proc assignStmt(g: Gen) =
  var l = noLoc()
  if not g.randomLoc({low(TyKind) .. high(TyKind)}, l, true): return
  g.store l, g.expr(l.ty, 2)

proc growable(g: Gen; l: Loc): bool =
  if not l.mutable: return false
  if l.derefs > 0: return not g.pure and g.vars[l.root].frozen != ReadOnly
  let f = g.vars[l.root].frozen
  result = f <= NoReplace or (f == NoResize and not l.whole)

proc seqStmt(g: Gen) =
  var l = noLoc()
  if not g.randomLoc({SeqT}, l, false) or not g.growable(l): return
  let el = g.types[l.ty].el
  let limit = "if " & l.text & ".len < " & $g.maxLen(l.ty) & ": "
  let shrinks = g.writable(l)
  case g.rnd(if shrinks: 14 else: 4)
  of 0, 1, 2: g.emit limit & l.text & ".add " & g.sunk(el, 2)
  of 3:
    let last = l.text & "[" & l.text & ".len - 1]"
    g.emit "if " & l.text & ".len > 0 and " & limit.substr(3) & l.text & ".add " & last
  of 4: g.emit "if " & l.text & ".len > 1: discard " & l.text & ".pop"
  of 5: g.emit "if " & l.text & ".len > 2: " & l.text & ".del " & $g.rnd(3)
  of 6: g.emit "if " & l.text & ".len > 2: " & l.text & ".delete " & $g.rnd(3)
  of 7: g.emit limit & l.text & " = " & l.text & " & " & g.small(l.ty)
  of 8: g.emit "turn(" & l.text & ")"
  of 9: g.emit l.text & ".shrink min(" & l.text & ".len, " & $g.rnd(5) & ")"
  of 10:
    let part = l.text & "[" & $g.rnd(2) & " .. " & $(1 + g.rnd(3)) & "]"
    g.emit "if " & l.text & ".len > 3: " & l.text & " = " & part
  of 11:
    if g.hasDefault(el): g.emit l.text & ".setLen " & $g.rnd(6)
  else:
    let value = if l.derefs == 0: g.avoiding(g.ownerOf(l), el, 2) else: g.expr(el, 0)
    g.emit "if " & l.text & ".len > 0: slot(" & l.text & ", " & l.text & ".len - 1) = " & value

proc stringStmt(g: Gen) =
  var l = noLoc()
  if not g.randomLoc({StrT}, l, true): return
  let limit = "if " & l.text & ".len < 60: "
  case g.rnd(5)
  of 0: g.emit limit & l.text & ".add '" & letter('A', g.rnd(26)) & "'"
  of 1: g.emit limit & l.text & " = " & l.text & " & " & g.small(l.ty)
  of 2: g.emit "if " & l.text & ".len > 0: " & l.text & "[" & l.text & ".len - 1] = '" & letter('A', g.rnd(26)) & "'"
  of 3: g.emit l.text & ".setLen min(" & l.text & ".len, " & $g.rnd(20) & ")"
  else: g.emit limit & l.text & ".add " & g.avoiding(g.ownerOf(l), l.ty, 1)

proc intStmt(g: Gen) =
  var l = noLoc()
  if not g.randomLoc({IntT}, l, true): return
  case g.rnd(4)
  of 0: g.emit "inc " & l.text
  of 1: g.emit l.text & " -= " & g.small(l.ty)
  of 2: g.emit l.text & " *= " & g.small(l.ty)
  else: g.emit l.text & " += " & g.small(l.ty)

proc setStmt(g: Gen) =
  var l = noLoc()
  if not g.randomLoc({SetT}, l, true): return
  g.emit l.text & (if g.chance(60): ".incl " else: ".excl ") & g.small(g.types[l.ty].el)

proc tableStmt(g: Gen) =
  var l = noLoc()
  if not g.randomLoc({TabT}, l, true): return
  let el = g.types[l.ty].el
  case g.rnd(4)
  of 0: g.emit l.text & ".del " & $g.rnd(8)
  of 1: g.emit l.text & ".mgetOrPut(" & $g.rnd(8) & ", " & g.sunk(el, 1) & ") = " & g.sunk(el, 1)
  else: g.emit l.text & "[" & $g.rnd(8) & "] = " & g.sunk(el, 2)

proc avoiding(g: Gen; owner, t, depth: int): string =
  ## An expression for a call that changes `owner` at the same time.
  g.avoid.add owner
  let old = g.avoidRefs
  g.avoidRefs = true
  result = g.sunk(t, depth)
  g.avoidRefs = old
  discard g.avoid.pop

proc moveStmt(g: Gen) =
  var a = noLoc()
  if not g.randomLoc({StrT .. HookT}, a, true) or a.viaBranch: return
  if a.derefs > 1 or (a.derefs == 1 and a.viaElem): return
  let owner = g.ownerOf(a)
  g.avoid.add owner
  var b = noLoc()
  let ok = g.anyLoc(a.ty, b, true)
  discard g.avoid.pop
  case g.rnd(7)
  of 0: g.emit "put(" & g.edited(a) & ", " & g.avoiding(owner, a.ty, 2) & ")"
  of 1: g.emit "putCopy(" & a.text & ", " & g.avoiding(owner, a.ty, 2) & ")"
  of 2: g.emit "putIf(" & a.text & ", " & g.avoiding(owner, a.ty, 2) & ", " & g.cond & ")"
  of 3:
    let value = "change(" & a.text & ", " & g.avoiding(owner, a.ty, 2) & ")"
    if ok and b.derefs == 0 and not b.viaElem: g.store b, value
    else: g.declareVar("v", value, a.ty, true)
  else:
    if not ok or (a.derefs > 0 and b.derefs > 0): return
    if g.chance(40): g.emit "swap(" & a.text & ", " & b.text & ")"
    elif g.hasDefault(a.ty): g.emit b.text & " = move(" & a.text & ")"

proc pokeStmt(g: Gen) =
  ## Writes through a pointer inside of a call, then reads the location by its name.
  var found: seq[int] = @[]
  for i in 0 ..< g.vars.len:
    let v = g.vars[i]
    let l = Loc(text: v.text, ty: v.ty, root: v.root, whole: v.whole, derefs: v.derefs, viaElem: false,
                viaBranch: false, mutable: v.mutable, base: "", field: "")
    if v.text.endsWith("[]") and g.writable(l): found.add i
  if found.len == 0 or g.pure: return
  let v = g.vars[found[g.rnd(found.len)]]
  let p = v.text.substr(0, v.text.len - 3)
  let value = g.avoiding(v.owner, v.ty, 1)
  if g.chance(50): g.emit "poke(" & p & ", " & value & ")"
  else: g.emit "pokeIn(Holder[" & g.spell(v.ty) & "](p: " & p & "), " & value & ")"
  if g.chance(50): g.note v.ty, g.vars[v.root].text

proc indexLoop(g: Gen) =
  ## Loops that the optimizer knows: copy, fill, shift, reverse, running sum. Both sides may be the same container.
  var l = noLoc()
  if not g.randomLoc({SeqT, ArrT}, l, true) or l.derefs > 0: return
  let ty = g.types[l.ty]
  let last = if ty.kind == ArrT: $ty.n else: l.text & ".len"
  let i = g.fresh("i")
  let k = g.rnd(3)
  var other = noLoc()
  if not g.anyLoc(l.ty, other) or other.derefs > 0 or g.chance(40): other = l
  let limit = if ty.kind == ArrT: last else: "min(" & last & ", " & other.text & ".len)"
  let source = other.text & "[" & i & " - " & $k & "]"
  g.cost = g.cost + g.times * 8
  case g.rnd(7)
  of 0, 1: g.emit "for " & i & " in " & $k & " ..< " & limit & ": " & l.text & "[" & i & "] = " & source
  of 2: g.emit "for " & i & " in countdown(" & limit & " - 1, " & $k & "): " & l.text & "[" & i & "] = " & source
  of 3:
    let value = g.declareVar("v", g.expr(ty.el, 1), ty.el, false)
    g.emit "for " & i & " in 0 ..< " & last & ": " & l.text & "[" & i & "] = " & g.vars[value].text
  of 4:
    let mirrored = l.text & "[" & last & " - 1 - " & i & "]"
    g.emit "for " & i & " in 0 ..< " & last & " div 2:"
    g.emit "  let t = " & l.text & "[" & i & "]"
    g.emit "  " & l.text & "[" & i & "] = " & mirrored
    g.emit "  " & mirrored & " = t"
  of 5:
    let sum = g.declareVar("v", "0", 0, true)
    let head = "for " & i & " in 0 ..< " & last & ": "
    g.emit head & g.vars[sum].text & " += cast[int](ck(" & l.text & "[" & i & "]))"
  else:
    if g.kind(ty.el) != IntT: return
    let target = l.text & "[" & i & "]"
    g.emit "for " & i & " in 1 ..< " & last & ": " & target & " = " & target & " + " & l.text & "[" & i & " - 1]"

proc noteStmt(g: Gen) =
  if g.pure: return
  let t = g.anyType
  g.note t, g.small(t)

# ---- calls

proc globalsFree(g: Gen): bool =
  ## May a routine that changes the globals be called here?
  result = true
  for i in 0 ..< g.vars.len:
    if g.vars[i].global and g.vars[i].frozen != Free: result = false

proc varArg(g: Gen; t: int; dest: var Loc): bool =
  ## A location for a `var` parameter. Behind a `ref` only a scalar, because the callee may reach it on another way.
  var found: seq[Loc] = @[]
  let all = g.locs
  for i in 0 ..< all.len:
    let l = all[i]
    if l.ty == t and g.writable(l) and not l.viaBranch:
      if l.derefs == 0 or (l.derefs == 1 and not l.viaElem and g.isScalar(t) and g.kind(g.vars[l.root].ty) == RefT):
        found.add l
  result = found.len > 0
  if result: dest = found[g.rnd(found.len)]

proc callArgs(g: Gen; r: Routine; args: var string): bool =
  result = true
  var texts: seq[string] = @[]
  let mark = g.avoid.len
  let oldRefs = g.avoidRefs
  let oldGlobals = g.usesGlobals
  if r.globals: g.usesGlobals = false
  for i in 0 ..< r.params.len:
    texts.add ""
    var l = noLoc()
    if r.params[i].mode == ByVar:
      if not g.varArg(r.params[i].ty, l):
        result = false
        break
      texts[i] = l.text
      g.avoid.add g.ownerOf(l)
  if result:
    for i in 0 ..< r.params.len:
      let t = r.params[i].ty
      if i == 0 and r.recursive: texts[i] = $g.rnd(4)
      elif r.params[i].mode != ByVar:
        g.avoidRefs = r.params[i].mode == ByValue and not g.isScalar(t)
        texts[i] = if r.params[i].mode == BySink: g.sunk(t, 1 + g.rnd(2)) else: g.expr(t, 1 + g.rnd(2))
      if i > 0: args.add ", "
      args.add texts[i]
  g.avoid.shrink mark
  g.avoidRefs = oldRefs
  g.usesGlobals = oldGlobals

proc useResult(g: Gen; t: int; call: string; globals: bool) =
  ## Puts the result of a call with side effects somewhere.
  var l = noLoc()
  if g.chance(50) and g.anyLoc(t, l, true) and l.derefs == 0 and not l.viaElem and not l.viaBranch:
    g.store l, call, globals and g.vars[l.root].global
  elif not g.pure and g.chance(30): g.note t, call
  else: g.declareVar("v", call, t, g.chance(50))

proc callStmt(g: Gen) =
  if g.pure or g.routines.len == 0: return
  let r = g.routines[g.rnd(g.routines.len)]
  if r.pure or not g.callable(r) or (r.raising and not g.canCallRaising): return
  if r.globals and (not g.usesGlobals or not g.globalsFree): return
  var args = ""
  if not g.callArgs(r, args): return
  g.cost = g.cost + g.times * r.cost
  if r.ret == NoType: g.emit r.name & "(" & args & ")"
  else: g.useResult(r.ret, r.name & "(" & args & ")", r.globals)

proc closureCall(g: Gen) =
  if g.closures.len == 0: return
  let c = g.closures[g.rnd(g.closures.len)]
  if g.cost + g.times * c.cost > MaxCost or (c.globals and not g.globalsFree): return
  for i in 0 ..< c.captures.len:
    if g.vars[c.captures[i]].frozen != Free: return
  g.cost = g.cost + g.times * c.cost
  # The argument is computed before, it may mention what the closure changes.
  let a = g.fresh("a")
  g.emit "let " & a & " = " & g.expr(0, 1)
  g.useResult(c.ret, c.name & "(" & a & ")", c.globals)

proc captured(g: Gen; captures: var seq[int]): seq[Var] =
  ## The variables that a new closure can use: all globals and some of the locals, which `captures` lists.
  result = @[]
  for i in 0 ..< g.vars.len:
    var v = g.vars[i]          # still frozen where a loop outside runs over it
    v.atLeast = 0
    v.branch = -1
    v.root = result.len
    v.owner = result.len
    if v.global: result.add v
    elif v.capturable and g.chance(60):
      result.add v
      captures.add i

proc closureBody(g: Gen; ret: int) =
  discard g.enter
  g.addVar("a", 0, false)
  g.stmts 1 + g.rnd(3)
  g.emit "result = " & g.expr(ret, 2)
  dec g.indent

proc closureStmt(g: Gen) =
  ## Declares a closure that captures some of the local variables by reference.
  if g.pure or not g.has("closure") or g.closures.len > 2 or g.depth > 50: return
  # A nested proc in a passive iterator is cut short, findings/passive-iterator-nested-proc.nim. The code of an inline
  # iterator may end up in one.
  if g.iter != NoIter and (g.passive or g.iter == InlineIter) and g.has("workaround"): return
  var c = Closure(name: "", ret: 0, captures: @[], globals: g.usesGlobals, cost: 0)
  let inner = g.captured(c.captures)
  let (vars, closures, cost, times, depth) = (g.vars, g.closures, g.cost, g.times, g.depth)
  let exits = g.closeExits
  g.vars = inner
  g.closures = @[]
  g.cost = 1
  g.times = 1
  g.depth = 100
  c.ret = g.anyType
  c.name = g.fresh("c")
  g.emit "let " & c.name & " {.used.} = proc (a: int): " & g.spell(c.ret) & " {.closure.} ="
  g.closureBody c.ret
  c.cost = g.cost
  g.reopen exits
  g.vars = vars
  g.closures = closures
  g.cost = cost
  g.times = times
  g.depth = depth
  g.closures.add c

# ---- control flow

proc ifStmt(g: Gen) =
  g.emit "if " & g.cond & ":"
  g.body 1 + g.rnd(3)
  if g.chance(25):
    g.emit "elif " & g.cond & ":"
    g.body 1 + g.rnd(2)
  if g.chance(50):
    g.emit "else:"
    g.body 1 + g.rnd(3)

proc loopBody(g: Gen; rounds, count: int) =
  let old = g.times
  let oldLoop = g.inLoop
  g.times = g.times * rounds
  g.inLoop = true
  g.stmts count
  g.inLoop = oldLoop
  g.times = old

proc rangeLoop(g: Gen) =
  let n = 2 + g.rnd(6)
  let i = g.fresh("i")
  let heads = [" in 0 ..< ", " in 1 .. ", " in countup(0, ", " in countdown(", " in down("]
  let k = g.rnd(5)
  g.emit "for " & i & heads[k] & $n & (if k < 2: ":" elif k == 3: ", 1):" else: "):")
  let s = g.enter
  g.addVar(i, 0, false)
  g.loopBody n, 1 + g.rnd(4)
  g.leave s

proc whileLoop(g: Gen) =
  let n = 2 + g.rnd(5)
  let w = g.fresh("w")
  g.emit "var " & w & " = 0"
  g.addVar(w, 0, false)
  g.emit "while " & w & " < " & $n & (if g.chance(50): " and " & g.cond else: "") & ":"
  let s = g.enter
  g.emit "inc " & w
  g.loopBody n, 1 + g.rnd(4)
  g.leave s

proc elementLoop(g: Gen) =
  ## A loop over a container. The body may not change it.
  var l = noLoc()
  if not g.randomLoc({SeqT, ArrT, TabT}, l, false) or l.derefs > 0: return
  let ty = g.types[l.ty]
  let x = g.fresh("x")
  let changes = g.writable(l) and g.chance(40)
  var second = ""
  if ty.kind == TabT:
    second = g.fresh("k")
    g.emit "for " & second & ", " & x & " in " & (if changes: "mpairs(" else: "pairs(") & l.text & "):"
  elif changes: g.emit "for " & x & " in mitems(" & l.text & "):"
  elif ty.kind == SeqT and g.chance(30): g.emit "for " & x & " in evens(" & l.text & "):"
  elif g.chance(30):
    second = g.fresh("k")
    g.emit "for " & second & ", " & x & " in pairs(" & l.text & "):"
  else: g.emit "for " & x & " in " & (if g.chance(50): "items(" & l.text & ")" else: l.text) & ":"
  let old = g.freeze(l.root, ReadOnly)
  let owner = g.ownerOf(l)
  let s = g.enter
  if second.len > 0: g.addVar(second, 0, false)
  let v = g.addVar(x, ty.el, changes)
  g.vars[v].owner = owner
  g.loopBody 5, 1 + g.rnd(3)
  g.leave s
  g.thaw(l.root, old)

proc enumCase(g: Gen) =
  let e = 11
  let n = g.types[e].n
  # A name of its own, because the branches may not change what stands behind `case`.
  g.emit "case " & g.vars[g.declareVar("v", g.expr(e, 1), e, false)].text
  for i in 0 ..< n - 1:
    g.emit "of " & g.value(e, i) & ":"
    g.body 1 + g.rnd(2)
  g.emit "else:"
  g.body 1 + g.rnd(2)

proc stringCase(g: Gen) =
  let t = 10
  var texts: seq[string] = @[]
  for i in 0 ..< 2 + g.rnd(3):
    let s = g.quoted(g.rnd(12))
    if s notin texts: texts.add s
  let v = g.declareVar("v", "pick(" & g.cond & ", " & texts[g.rnd(texts.len)] & ", " & g.expr(t, 1) & ")", t, false)
  g.emit "case " & g.vars[v].text
  for i in 0 ..< texts.len:
    g.emit "of " & texts[i] & ":"
    g.body 1
  g.emit "else:"
  g.body 1

proc intCase(g: Gen) =
  let v = g.declareVar("v", "int(" & g.expr(1, 1) & " mod 12'u64)", 0, false)
  g.emit "case " & g.vars[v].text
  for label in ["0, 7", "1", "2 .. 5"]:
    if label == "1" or g.chance(70):
      g.emit "of " & label & ":"
      g.body 1
  g.emit "else:"
  g.body 1

proc branches(g: Gen; v, first: int; selector: string) =
  ## A `case` over a variant. Inside of a branch its fields can be used.
  let ty = g.types[g.vars[v].ty]
  let n = g.types[ty.el].n
  let old = g.vars[v].branch
  g.emit "case " & g.vars[v].text & "." & selector
  for i in 0 ..< n:
    g.emit "of " & g.value(ty.el, i) & ":"
    g.vars[v].branch = first + i
    g.body 1 + g.rnd(3)
    if first == 0 and i == ty.inner:
      inc g.indent
      g.branches v, n, "kind2"
      dec g.indent
  g.vars[v].branch = old

proc variantCase(g: Gen) =
  var found: seq[int] = @[]
  for i in 0 ..< g.vars.len:
    if g.kind(g.vars[i].ty) == CaseT and g.vars[i].root == i and (g.usesGlobals or not g.vars[i].global): found.add i
  if found.len == 0: return
  let v = found[g.rnd(found.len)]
  let old = g.freeze(v, NoReplace)
  g.branches v, 0, "kind"
  g.thaw(v, old)

proc guarded(g: Gen; count: int) =
  ## `if s.len > n:` with statements that index `s`.
  var found: seq[int] = @[]
  for i in 0 ..< g.vars.len:
    if g.kind(g.vars[i].ty) == SeqT and g.vars[i].root == i and (g.usesGlobals or not g.vars[i].global): found.add i
  if found.len == 0: return
  let v = found[g.rnd(found.len)]
  let n = g.rnd(3)
  let old = g.freeze(v, NoReplace)
  let oldLen = g.vars[v].atLeast
  g.emit "if " & g.vars[v].text & ".len > " & $n & ":"
  g.vars[v].atLeast = max(oldLen, n + 1)
  g.body count
  g.vars[v].atLeast = oldLen
  g.thaw(v, old)

proc addrStmt(g: Gen) =
  ## A pointer to a location that lives long enough, and statements that use both names.
  if not g.has("addr"): return
  var l = noLoc()
  if not g.randomLoc({low(TyKind) .. high(TyKind)}, l, true) or l.viaBranch: return
  if l.derefs > 0 and not l.text.startsWith(g.vars[l.root].text & "."): return
  if l.derefs > 0 and (l.derefs > 1 or l.viaElem or g.kind(g.vars[l.root].ty) != RefT): return
  g.emit "block:"
  let s = g.enter
  var text = l.text
  var root = l.root
  if l.derefs > 0:
    # Keeps the object alive.
    let k = g.declareVar("k", g.vars[l.root].text, g.vars[l.root].ty, false)
    text = g.vars[k].text & l.text.substr(g.vars[l.root].text.len)
    root = k
  let p = g.fresh("p")
  g.emit "let " & p & " {.used.} = addr " & text
  let v = g.addVar(p & "[]", l.ty, true)
  g.vars[v].root = root
  g.vars[v].owner = g.vars[root].owner
  g.vars[v].whole = l.whole
  g.vars[v].derefs = l.derefs
  let old = g.vars[root].frozen
  if l.viaElem: discard g.freeze(root, NoResize)
  g.stmts 1 + g.rnd(3)
  g.pokeStmt
  g.stmts 1
  g.thaw(root, old)
  g.leave s

proc walkStmt(g: Gen) =
  ## Follows `next` of a ref object.
  var l = noLoc()
  if not g.randomLoc({RefT}, l, false): return
  if g.chance(25) and not g.pure:
    g.emit l.text & ".next = nil"
    return
  let n = g.fresh("n")
  g.emit "let " & n & " = " & l.text & ".next"
  g.emit "if " & n & " != nil:"
  let s = g.enter
  g.declareVar("m", n, l.ty, false)
  g.stmts 1 + g.rnd(3)
  g.leave s

proc derivedStmt(g: Gen) =
  ## Reads or changes a field that only a derived type has.
  var l = noLoc()
  if not g.randomLoc({RefT}, l, false) or g.types[l.ty].n == 0: return
  let level = 1 + g.rnd(g.types[l.ty].n)
  let name = g.derivedName(l.ty, level)
  let field = name & "(" & l.text & ")" & (if level == 1: ".extra" else: ".more")
  let el = g.types[l.ty].el
  g.emit "if " & l.text & " of " & name & ":"
  let s = g.enter
  if not g.pure and g.chance(50): g.emit field & " = " & g.sunk(el, 1)
  elif g.pure: g.declareVar("v", field, el, true)
  else: g.note el, field
  g.leave s

proc templateStmt(g: Gen) =
  if not g.has("template") or g.copies * 2 > MaxCopies: return
  let unless = g.chance(50)
  let (inLoop, copies) = (g.inLoop, g.copies)
  g.emit (if unless: "unless " & g.cond & ":" else: "twice:")
  g.inLoop = false
  if not unless:
    g.copies = 2 * copies
    g.times = 2 * g.times
  g.body 1 + g.rnd(3)
  if not unless: g.times = g.times div 2
  g.inLoop = inLoop
  g.copies = copies

const Errors = ["ValueError", "IndexError", "KeyError", "IOError"]

proc yieldStmt*(g: Gen) =
  if g.yields == NoType or g.rounds > 40: return
  g.emit "yield " & g.expr(g.yields, 2)
  g.rounds = g.rounds + g.times
  g.yieldCount = g.yieldCount + g.copies

proc iterLoop(g: Gen) =
  ## A loop over a generated iterator. Its arguments are variables of their own, so that the body can change the others.
  var found: seq[int] = @[]
  for i in 0 ..< g.routines.len:
    let r = g.routines[i]
    let fits = g.cost + g.times * r.cost <= MaxCost and g.copies * r.yieldCount <= MaxCopies
    if r.iter != NoIter and fits and
       ((r.iter == InlineIter and not r.passive) or g.iter == NoIter or not g.has("workaround")): found.add i
  if found.len == 0 or g.pure: return
  let r = g.routines[found[g.rnd(found.len)]]
  g.cost = g.cost + g.times * r.cost
  g.emit "block:"
  let s = g.enter
  var args = ""
  for i in 0 ..< r.params.len:
    let v = g.declareVar("a", g.expr(r.params[i].ty, 1), r.params[i].ty, false)
    if i > 0: args.add ", "
    args.add g.vars[v].text
  let x = g.fresh("x")
  g.emit "for " & x & " in " & r.name & "(" & args & ")" & (if r.iter == ClosureIter: "():" else: ":")
  let inner = g.enter
  g.addVar(x, r.ret, false)
  let copies = g.copies
  if r.iter == InlineIter: g.copies = g.copies * max(r.yieldCount, 1)
  g.loopBody r.rounds, 1 + g.rnd(3)
  g.copies = copies
  g.leave inner
  g.leave s

proc raiseStmt(g: Gen) =
  if g.canRaise and g.has("raise"): g.emit "if " & g.cond & ": raise " & Errors[g.rnd(4)]

proc closing(g: Gen; count: int) =
  ## The body of a `finally` or a `defer`.
  let exits = g.closeExits
  g.body count
  g.reopen exits

proc tryStmt(g: Gen) =
  if not g.has("raise"): return
  let old = g.canRaise
  let yields = g.yields
  # The `try` of an inline iterator would also catch what the loop body raises.
  if g.iter != ClosureIter: g.yields = NoType
  g.emit "try:"
  let catches = not old or g.chance(70)
  g.canRaise = true
  let s = g.enter
  g.stmts 1 + g.rnd(3)
  g.raiseStmt
  g.stmts 1
  g.leave s
  g.canRaise = old
  g.yields = NoType
  if catches:
    if g.chance(50) and not g.pure:
      let e = g.fresh("e")
      g.emit "except ErrorCode as " & e & ":"
      g.emit "  note(" & $g.names & ", uint64(ord(" & e & ")))"
    else: g.emit "except:"
    g.body 1 + g.rnd(2)
  if not catches or g.chance(40):
    g.emit "finally:"
    g.closing 1 + g.rnd(2)
  g.yields = yields

proc deferStmt(g: Gen) =
  if not g.has("defer") or g.depth > 50: return
  g.emit "defer:"
  g.closing 1 + g.rnd(2)

proc borrowedResult(g: Gen): bool =
  result = false
  for i in 0 ..< g.vars.len:
    if g.vars[i].text == "result" and g.vars[i].frozen == ReadOnly: result = true

proc jumpStmt(g: Gen) =
  if g.inLoop and g.chance(60): g.emit "if " & g.cond & ": " & (if g.chance(50): "break" else: "continue")
  elif g.canReturn and not g.borrowedResult:
    g.emit "if " & g.cond & ": return" & (if g.ret == NoType: "" else: " " & g.expr(g.ret, 1))

proc nested(g: Gen) =
  case g.rnd(20)
  of 0, 1: g.ifStmt
  of 2: g.rangeLoop
  of 3: g.whileLoop
  of 4, 5: g.elementLoop
  of 6: g.enumCase
  of 7: g.variantCase
  of 8: g.tryStmt
  of 9: g.addrStmt
  of 10: g.walkStmt
  of 11, 12: g.iterLoop
  of 13: g.stringCase
  of 14: g.intCase
  of 15, 16: g.templateStmt
  else: g.guarded 2 + g.rnd(3)

proc stmt(g: Gen) =
  inc g.depth
  g.cost = g.cost + g.times
  let deep = g.depth mod 100 > 4 or g.cost > MaxCost div 2
  case g.rnd(45)
  of 0 .. 3: g.declStmt
  of 4 .. 7: g.assignStmt
  of 8, 9: g.seqStmt
  of 10: g.stringStmt
  of 11: g.intStmt
  of 12: g.setStmt
  of 13: g.tableStmt
  of 14, 15: g.moveStmt
  of 16: g.noteStmt
  of 17 .. 20: g.callStmt
  of 21: g.closureStmt
  of 22, 23: g.closureCall
  of 24: g.raiseStmt
  of 25: g.jumpStmt
  of 26: g.deferStmt
  of 27: g.yieldStmt
  of 28, 29: g.indexLoop
  of 30: g.pokeStmt
  of 31, 32: g.derivedStmt
  of 33, 34: g.valueStmt
  of 35: g.unpackStmt
  else:
    if not deep: g.nested
  dec g.depth

proc stmts*(g: Gen; count: int) =
  let start = g.outp.len
  for i in 0 ..< count:
    let before = g.outp.len
    for tries in 0 ..< 4:
      if g.outp.len == before: g.stmt
  if g.outp.len == start: g.emit "discard"
