## Expressions. All of them are free of side effects apart from the hooks: the order of evaluation is not defined.
import std / strutils
import world, decls, access, generics, inherit

# ---- locations

proc under(g: Gen; result0: var seq[Loc]; base: Loc; branch, atLeast, depth: int)

proc child(g: Gen; dest: var seq[Loc]; base: Loc; suffix: string; ty: int; viaRef, viaElem, viaBranch: bool;
           depth: int; field = "") =
  let l = Loc(text: base.text & suffix, ty: ty, root: base.root, whole: false, derefs: base.derefs + ord(viaRef),
              viaElem: base.viaElem or viaElem, viaBranch: base.viaBranch or viaBranch,
              mutable: base.mutable or viaRef, base: base.text, field: field)
  dest.add l
  g.under(dest, l, -1, 0, depth - 1)

proc arrayIndex*(g: Gen; n: int): string

proc under(g: Gen; result0: var seq[Loc]; base: Loc; branch, atLeast, depth: int) =
  ## Adds the locations inside of `base`.
  if depth <= 0: return
  let ty = g.types[base.ty]
  if ty.kind == RefT and g.avoidRefs: return
  case ty.kind
  of ArrT: g.child(result0, base, "[" & g.arrayIndex(ty.n) & "]", ty.el, false, false, false, depth)
  of SeqT:
    if atLeast > 0:
      g.child(result0, base, "[" & g.arrayIndex(atLeast) & "]", ty.el, false, true, false, depth)
  of TupT:
    for i in 0 ..< ty.fields.len:
      g.child(result0, base, "[" & $i & "]", ty.fields[i].ty, false, false, false, depth)
  of ObjT, RefT, CaseT:
    for i in 0 ..< ty.fields.len:
      let f = ty.fields[i]
      if f.branch == -1 or f.branch == branch:
        let field = if g.accessible(base.ty, i) and ty.generic < 0: $base.ty & f.name else: ""
        g.child(result0, base, "." & f.name, f.ty, ty.kind == RefT, false, f.branch >= 0, depth, field)
  else: discard

proc locs*(g: Gen): seq[Loc] =
  ## Every variable in scope and a random selection of what is inside of them.
  result = @[]
  for i in 0 ..< g.vars.len:
    let v = g.vars[i]
    if (v.global and not g.usesGlobals) or (v.derefs > 0 and g.avoidRefs) or
       (g.sinking and g.vars[v.root].frozen == ReadOnly): continue
    var skip = false
    for j in 0 ..< g.avoid.len:
      if g.avoid[j] == v.owner: skip = true
    if skip: continue
    let base = Loc(text: v.text, ty: v.ty, root: v.root, whole: v.whole, derefs: v.derefs, viaElem: false,
                   viaBranch: false, mutable: v.mutable, base: "", field: "")
    result.add base
    g.under(result, base, v.branch, v.atLeast, 3)

proc writable*(g: Gen; l: Loc): bool =
  ## May this location get a new value here?
  if not l.mutable: return false
  if l.derefs > 0: return not g.pure and g.vars[l.root].frozen != ReadOnly
  let f = g.vars[l.root].frozen
  result = f == Free or (f <= NoResize and not l.whole)

proc anyLoc*(g: Gen; ty: int; dest: var Loc; forWrite = false): bool =
  ## A random location of the type.
  var found: seq[Loc] = @[]
  let all = g.locs
  for i in 0 ..< all.len:
    if all[i].ty == ty and (not forWrite or g.writable(all[i])): found.add all[i]
  result = found.len > 0
  if result: dest = found[g.rnd(found.len)]

proc noLoc*(): Loc =
  Loc(text: "", ty: 0, root: 0, whole: false, derefs: 0, viaElem: false, viaBranch: false, mutable: false,
      base: "", field: "")

proc sunkLoc(g: Gen; l: Loc): string =
  ## An element of a parameter borrows the whole parameter, and the next argument may sink it. A copy borrows nothing.
  if l.text.contains('[') and g.kind(l.ty) > EnumT: "copyOf(" & l.text & ")" else: l.text

# ---- values

proc expr*(g: Gen; t: int; depth: int): string

proc quoted*(g: Gen; n: int): string =
  result = "\""
  for i in 0 ..< n: result.add letter('a', g.rnd(26))
  result.add '"'

proc literal(g: Gen; t: int): string =
  let ty = g.types[t]
  case ty.kind
  of IntT:
    var v = 0'u64
    let limit = if ty.signed: ty.bits - 1 else: ty.bits
    case g.rnd(4)
    of 0: v = uint64(g.rnd(4))
    of 1: v = uint64(g.rnd(100))
    of 2: v = (if limit == 64: high(uint64) else: (1'u64 shl limit) - 1'u64) - uint64(g.rnd(2))
    else: v = next(g.r) shr (64 - limit)
    result = $v
    let suffix = if ty.name == "int": "" else: "'" & (if ty.signed: "i" else: "u") & $ty.bits
    if ty.signed and g.chance(30): result = "(-" & result & suffix & ")"
    else: result.add suffix
  of FloatT:
    let special = ["0.1", "1e300", "5e-324", "(-0.0)", "1234567.891", "1e22"]
    result = if g.chance(25): special[g.rnd(special.len)] else: $g.rnd(50) & "." & (if g.chance(50): "5" else: "25")
  of BoolT: result = if g.chance(50): "true" else: "false"
  of StrT:
    result = g.quoted(if g.chance(60): g.rnd(6) else: 5 + g.rnd(30))     # up to 14 or so are stored inline
  else: result = g.value(t, g.rnd(ty.n))

proc arrayIndex*(g: Gen; n: int): string =
  ## An index below `n`: a constant or computed.
  result = $g.rnd(n)
  if g.depth < 2 and g.chance(35):
    inc g.depth, 2
    result = "int(" & g.expr(1, 1) & " mod " & $n & "'u64)"
    dec g.depth, 2

proc varying(g: Gen; t, depth: int): string =
  ## Not a bare literal: the compiler rejects a constant that overflows.
  result = g.expr(t, depth)
  if result[0] in {'0'..'9'} or (result.len > 2 and result[0] == '(' and result[1] == '-' and result[2] in {'0'..'9'}):
    result = "same(" & result & ")"

proc intExpr(g: Gen; t, depth: int): string =
  let ty = g.types[t]
  let d = depth - 1
  case g.rnd(12)
  of 0, 1, 2:
    let ops = ["+", "-", "*", "xor", "and", "or"]
    result = "(" & g.varying(t, d) & " " & ops[g.rnd(6)] & " " & g.expr(t, d) & ")"
  of 3:
    result = "(" & g.varying(t, d) & (if g.chance(50): " shl " else: " shr ") & $g.rnd(ty.bits) & ")"
  of 4:
    let amount = "int(" & g.expr(1, d) & " mod " & $ty.bits & "'u64)"
    result = "(" & g.varying(t, d) & (if g.chance(50): " shl " else: " shr ") & amount & ")"
  of 5:
    result = "(" & g.varying(t, d) & (if g.chance(50): " div (" else: " mod (") & g.expr(t, d) & " or " &
             (if ty.name == "int": "1" else: "1'" & (if ty.signed: "i" else: "u") & $ty.bits) & "))"
  of 6:
    result = "cast[" & ty.name & "](ck(" & g.expr(g.rnd(g.types.len), d) & "))"
  of 7, 8:
    # From another width. Unsigned targets wrap, a signed one gets the bits by a cast.
    let other = g.rnd(8)
    let o = g.types[other]
    let widens = o.bits < ty.bits and (not o.signed or ty.signed)
    if not ty.signed or widens or other == t: result = ty.name & "(" & g.varying(other, d) & ")"
    elif o.bits >= ty.bits: result = "cast[" & ty.name & "](" & g.varying(other, d) & ")"
    else: result = "(not " & g.varying(t, d) & ")"
  of 9: result = (if ty.signed: "(-" else: "(not ") & g.varying(t, d) & ")"
  of 10:
    var l = noLoc()
    let all = g.locs
    result = ""
    for i in 0 ..< all.len:
      if g.kind(all[i].ty) in {SeqT, StrT, TabT} and g.chance(40): l = all[i]
    if l.text.len > 0: result = "cast[" & ty.name & "](" & l.text & ".len)"
    else: result = g.literal(t)
  else: result = "(if " & g.expr(9, d) & ": " & g.expr(t, d) & " else: " & g.expr(t, d) & ")"

proc boolExpr(g: Gen; depth: int): string =
  let d = depth - 1
  case g.rnd(6)
  of 0: result = "(" & g.expr(9, d) & (if g.chance(50): " and " else: " or ") & g.expr(9, d) & ")"
  of 1: result = "(not " & g.expr(9, d) & ")"
  of 2:
    let e = 11
    if g.has("set"): result = "(" & g.expr(e, d) & " in " & g.expr(12, d) & ")"
    else: result = "(" & g.expr(e, d) & " == " & g.expr(e, d) & ")"
  of 3:
    result = "(" & g.expr(10, d) & (if g.chance(60): " == " else: " < ") & g.expr(10, d) & ")"
  else:
    let t = g.rnd(9)
    let ops = ["==", "<", "<=", "!=", ">"]
    result = "(" & g.expr(t, d) & " " & ops[g.rnd(5)] & " " & g.expr(t, d) & ")"

proc sunk*(g: Gen; t, depth: int): string =
  ## The argument for a `sink` parameter.
  let old = g.sinking
  g.sinking = true
  result = g.expr(t, depth)
  g.sinking = old

proc fields(g: Gen; t, branch, d: int; first: var bool): string =
  result = ""
  let ty = g.types[t]
  for i in 0 ..< ty.fields.len:
    if ty.fields[i].branch == branch:
      if not first: result.add ", "
      first = false
      if ty.kind != TupT: result.add ty.fields[i].name & ": "
      result.add g.sunk(ty.fields[i].ty, d)

proc number(g: Gen; depth: int): string =
  ## A number as text. That of a float is the shortest one that gives the same float again.
  case g.rnd(4)
  of 0: result = "$" & g.expr(8, depth)
  of 1: result = "$float32(" & g.expr(8, depth) & ")"
  else: result = "$" & g.expr(0, depth)

proc construct*(g: Gen; t, depth: int): string =
  ## A new value made in place.
  let ty = g.types[t]
  let d = depth - 1
  var first = true
  case ty.kind
  of StrT:
    case g.rnd(5)
    of 0: result = "(" & g.expr(t, d) & " & " & g.literal(t) & ")"
    of 1: result = g.number(d)
    of 2: result = "cut(" & g.expr(t, d) & ", " & g.expr(1, d) & ")"
    else: result = g.literal(t)
  of SetT:
    result = "{" & g.literal(ty.el) & "}"
    if depth > 0:
      let ops = [" + ", " - ", " * "]
      result = "(" & g.expr(t, d) & ops[g.rnd(3)] & result & ")"
  of ArrT, SeqT:
    let n = if ty.kind == ArrT: ty.n elif depth > 0: g.rnd(4) else: 1
    if n == 0: return "newSeq[" & g.spell(ty.el) & "]()"
    result = if ty.kind == SeqT: "@[" else: "["
    for i in 0 ..< n:
      if i > 0: result.add ", "
      result.add g.sunk(ty.el, d)
    result.add "]"
  of TabT:
    result = "toTable([(" & $g.rnd(5) & ", " & g.sunk(ty.el, d) & "), (" & $(5 + g.rnd(5)) & ", " &
             g.sunk(ty.el, d) & ")])"
  of ObjT: result = ty.name & "(" & g.fields(t, -1, d, first) & ")"
  of TupT: result = "(" & g.fields(t, -1, d, first) & ")"
  of CaseT:
    let n = g.types[ty.el].n
    let b = g.rnd(n)
    first = false
    result = ty.name & "(kind: " & g.value(ty.el, b) & g.fields(t, -1, d, first) & g.fields(t, b, d, first)
    if b == ty.inner:
      let i = g.rnd(n)
      result.add ", kind2: " & g.value(ty.el, i) & g.fields(t, n + i, d, first)
    result.add ")"
  of RefT:
    let level = g.rnd(ty.n + 1)
    result = g.derivedName(t, level) & "(" & g.fields(t, -1, d, first)
    var l = noLoc()
    if g.chance(60) and g.anyLoc(t, l): result.add ", next: " & l.text
    else: result.add ", next: nil"
    if level > 0: result.add ", extra: " & g.sunk(ty.el, d)
    if level > 1: result.add ", more: " & g.sunk(ty.el, d)
    result.add ")"
    if level > 0: result = ty.name & "(" & result & ")"
  of DistT: result = ty.name & "(" & g.sunk(ty.el, d) & ")"
  of OwnT: result = "owned(" & g.sunk(ty.el, d) & ")"
  of HookT: result = "make" & ty.name & "(" & $g.rnd(1000) & ")"
  of EnumT: result = "to" & ty.name & "(" & g.expr(1, d) & ")"
  else: result = g.literal(t)

proc onlyByVariable(g: Gen; t: int): bool =
  ## A new object in the arguments of a call makes invalid C in a closure iterator, findings/yield-call-with-object.nim.
  g.framed and g.has("workaround") and g.kind(t) in {ArrT, ObjT, TupT, CaseT}

proc passed(g: Gen; t, depth: int): string =
  ## An argument that is not sunk, or "" if there is none.
  if g.onlyByVariable(t):
    var l = noLoc()
    result = if g.anyLoc(t, l): l.text else: ""
  else: result = g.expr(t, depth)

proc callable*(g: Gen; r: Routine): bool =
  ## A closure iterator that calls a passive proc crashes the compiler, findings/iterator-passive-call.nim.
  ## Templates are left out of coroutines because they build objects in arguments, see `onlyByVariable`.
  r.iter == NoIter and g.cost + g.times * r.cost <= MaxCost and
    (not g.has("workaround") or not (r.passive and g.iter != NoIter or r.expands and g.framed))

proc pureCall(g: Gen; t, depth: int): string =
  ## A call of a routine without side effects that returns the type, or "".
  result = ""
  var found: seq[int] = @[]
  for i in 0 ..< g.routines.len:
    let r = g.routines[i]
    if r.pure and r.ret == t and g.callable(r): found.add i
  if found.len == 0: return
  let r = g.routines[found[g.rnd(found.len)]]
  g.cost = g.cost + g.times * r.cost
  result = r.name & "("
  for i in 0 ..< r.params.len:
    if i > 0: result.add ", "
    if i == 0 and r.recursive: result.add $g.rnd(4)
    elif r.params[i].mode == BySink or r.expands: result.add g.sunk(r.params[i].ty, depth - 1)
    else:
      let arg = g.passed(r.params[i].ty, depth - 1)
      if arg.len == 0: return ""
      result.add arg
  result.add ")"

proc canCallRaising*(g: Gen): bool =
  ## Such a call in a `try` of a closure iterator crashes the compiler, findings/iterator-raising-call.nim. The code of
  ## an inline iterator may end up in a closure iterator.
  g.canRaise and g.has("raise") and (g.iter == NoIter or not g.has("workaround"))

proc unwrapped(g: Gen; t, depth: int): string =
  ## The type out of a distinct one or by a proc of a generic object, or "".
  result = ""
  for i in 0 ..< g.types.len:
    if g.kind(i) == DistT and g.types[i].el == t and g.chance(50):
      return g.spell(t) & "(" & g.expr(i, depth) & ")"
  var wanted = 0
  let name = g.genericCall(t, wanted)
  if name.len > 0 and wanted == t:
    result = name & "(" & g.sunk(t, depth) & ", " & g.sunk(g.types[t].fields[0].ty, depth) & ")"
  elif name.len > 0: result = name & "(" & g.expr(wanted, depth) & ")"

proc helperCall(g: Gen; t, depth: int): string =
  let d = depth - 1
  result = ""
  if g.onlyByVariable(t): return
  if g.canCallRaising and g.chance(20):
    return "check(" & g.sunk(t, d) & ", " & g.expr(9, d) & " and " & g.expr(9, d) & ")"
  if g.chance(25): return g.unwrapped(t, d)
  case g.rnd(7)
  of 0: result = "pick(" & g.expr(9, d) & ", " & g.expr(t, d) & ", " & g.expr(t, d) & ")"
  of 1: result = "choose(" & g.expr(9, d) & ", " & g.sunk(t, d) & ", " & g.sunk(t, d) & ")"
  of 2: result = (if g.chance(50): "same(" else: "relay(") & g.sunk(t, d) & ")"
  of 3: result = "copyOf(" & g.expr(t, d) & ")"
  of 4: result = "(if " & g.expr(9, d) & ": " & g.expr(t, d) & " else: " & g.expr(t, d) & ")"
  of 5:
    for i in 0 ..< g.types.len:
      let ty = g.types[i]
      if ty.kind == SeqT and ty.el == t:
        return "at(" & g.expr(i, d) & ", " & g.expr(1, d) & ", " & g.expr(t, d) & ")"
  else:
    for i in 0 ..< g.types.len:
      let ty = g.types[i]
      if ty.kind == TabT and ty.el == t:
        return "getOrDefault(" & g.expr(i, d) & ", " & $g.rnd(8) & ", " & g.expr(t, d) & ")"

proc expr*(g: Gen; t: int; depth: int): string =
  var l = noLoc()
  let k = g.kind(t)
  if depth <= 0 or g.chance(45):
    if g.chance(85) and g.anyLoc(t, l): return (if g.sinking: g.sunkLoc(l) else: g.seen(l))
    if depth <= 0: return (if k in {IntT, FloatT, BoolT, StrT, EnumT}: g.literal(t) else: g.construct(t, 0))
  if g.chance(20):
    result = g.pureCall(t, depth)
    if result.len > 0: return
  if g.chance(if k < StrT: 8 else: 35):
    result = g.helperCall(t, depth)
    if result.len > 0: return
  case k
  of IntT: result = g.intExpr(t, depth)
  of FloatT:
    case g.rnd(4)
    of 0: result = "float(" & g.expr(4, depth - 1) & ")"       # from int16, exact
    of 1: result = "(" & g.expr(t, depth - 1) & (if g.chance(50): " * " else: " / ") & g.expr(t, depth - 1) & ")"
    else: result = "(" & g.expr(t, depth - 1) & (if g.chance(50): " + " else: " - ") & g.expr(t, depth - 1) & ")"
  of BoolT: result = g.boolExpr(depth)
  else: result = g.construct(t, depth)
