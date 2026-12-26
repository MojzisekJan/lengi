## The fixed part of a program and the declarations of its types.
import std / strutils
import world, decls, hooks, variants, inherit, access, generics

const Imports* = """
{.feature: "assumeSync".}
{.feature: "canraise".}
import std / [syncio, tables, formatfloat, strutils, parseutils, deques, algorithm]
"""

const Helpers = """

var
  sum* = 0'u64          # the checksum so far
  lines* = 0
  live* = 0             # hooked objects that are alive
  order* = 0'u64        # in which order they were destroyed

proc mix*(h, v: uint64): uint64 =
  let x = (h xor v) * 0x100000001b3'u64
  result = x xor (x shr 29)

proc note*(id: int; v: uint64) =
  sum = mix(sum, v)
  if lines < 200:
    inc lines
    echo id, " ", v

proc ck*(x: int): uint64 = uint64(x)
proc ck*(x: int8): uint64 = uint64(x)
proc ck*(x: int16): uint64 = uint64(x)
proc ck*(x: int32): uint64 = uint64(x)
proc ck*(x: uint8): uint64 = uint64(x)
proc ck*(x: uint16): uint64 = uint64(x)
proc ck*(x: uint32): uint64 = uint64(x)
proc ck*(x: uint64): uint64 = x
proc ck*(x: bool): uint64 = (if x: 1'u64 else: 2'u64)
proc ck*(x: float): uint64 = (if x == x: cast[uint64](x) else: 3'u64)
proc ck*(x: string): uint64 =
  result = uint64(x.len)
  for c in items(x): result = mix(result, uint64(ord(c)))

proc pick*[T](c: bool; a, b: T): T = (if c: a else: b)
proc choose*[T](c: bool; a, b: sink T): T = (if c: a else: b)
proc same*[T](x: sink T): T = x
proc relay*[T](x: sink T): T = same(same(x))
proc copyOf*[T](x: T): T {.noinline.} = x
proc put*[T](d: var T; x: sink T) = d = x
proc putCopy*[T](d: var T; x: T) {.noinline.} = d = x
proc putIf*[T](d: var T; x: sink T; c: bool) =
  if c: d = x
proc change*[T](d: var T; x: sink T): T =
  result = d
  d = x
proc check*[T](x: sink T; c: bool): T {.raises.} =
  if c: raise ValueError
  result = x
proc at*[T](s: seq[T]; u: uint64; other: T): T =
  if s.len > 0: s[int(u mod uint64(s.len))] else: other
proc slot*[T](s: var seq[T]; i: int): var T = s[i]
proc poke*[T](p: ptr T; x: sink T) {.noinline.} = p[] = x
type Holder*[T] = object
  p*: ptr T
proc pokeIn*[T](h: Holder[T]; x: sink T) {.noinline.} = h.p[] = x
proc turn*[T](s: var seq[T]) =
  if s.len > 1:
    let x = s[0]
    for i in 1 ..< s.len: s[i - 1] = s[i]
    s[s.len - 1] = x
proc cut*(s: string; u: uint64): string =
  if s.len > 0: s.substr(int(u mod uint64(s.len))) else: ""
iterator evens*[T](s: seq[T]): T =
  var i = 0
  while i < s.len:
    yield s[i]
    inc i, 2
iterator down*(n: int): int =
  var i = n
  while i > 0:
    dec i
    if i == 5: continue
    yield i
    if i == 1: break
template twice*(body: untyped) =
  block:
    body
  block:
    body
template unless*(c: bool; body: untyped) =
  if not c:
    body
"""

proc enumDecl(g: Gen; t: int): string =
  let ty = g.types[t]
  result = "type " & ty.name & "* = enum "
  for i in 0 ..< ty.n:
    if i > 0: result.add ", "
    result.add g.value(t, i)
  result.add "\nproc ck*(x: $N): uint64 = uint64(ord(x)) + 5'u64\nproc to$N*(u: uint64): $N =\n  case u mod "
  result.add $ty.n & "'u64\n"
  for i in 0 ..< ty.n - 1: result.add "  of " & $i & "'u64: " & g.value(t, i) & "\n"
  result.add "  else: " & g.value(t, ty.n - 1) & "\n"
  result = result.replace("$N", ty.name)

proc declare(g: Gen; t: int): string =
  let ty = g.types[t]
  case ty.kind
  of EnumT: result = g.enumDecl(t)
  of SetT:
    result = "proc ck*(x: " & ty.name & "): uint64 =\n  result = 1'u64\n"
    for i in 0 ..< g.types[ty.el].n:
      result.add "  if " & g.value(ty.el, i) & " in x: result = result + " & $(2 shl i) & "'u64\n"
  of ArrT:
    result = "proc ck*(x: " & ty.name & "): uint64 =\n  result = 9'u64\n" &
             "  for i in 0 ..< " & $ty.n & ": result = mix(result, ck(x[i]))\n"
  of SeqT:
    result = "proc ck*(x: " & ty.name & "): uint64 =\n  result = uint64(x.len)\n" &
             "  for e in items(x): result = mix(result, ck(e))\n"
  of TabT:
    result = "proc ck*(x: " & ty.name & "): uint64 =\n  result = uint64(x.len)\n" &
             "  for k, v in pairs(x): result = mix(mix(result, ck(k)), ck(v))\n"
  of ObjT:
    result = (if ty.generic < 0: "type " & ty.name & "* = object\n" & g.fieldDecls(t, -1, "  ") else: ty.decl) &
             "proc ck*(x: " & ty.name & "): uint64 =\n  result = 13'u64\n" & g.ckFields(t, -1, "  ")
    if ty.generic < 0: result.add g.accessDecl(t)
  of TupT:
    result = "proc ck*(x: " & ty.name & "): uint64 =\n  result = 15'u64\n" & g.ckFields(t, -1, "  ")
  of CaseT: result = g.caseDecl(t)
  of RefT: result = g.refDecl(t)
  of HookT: result = g.hookDecl(ty.name)
  of OwnT: result = ownedCk(ty.name)
  of DistT:
    let base = g.spell(ty.el)
    result = "type " & ty.name & "* = distinct " & base & "\n" &
             "proc ck*(x: " & ty.name & "): uint64 = ck(" & base & "(x)) + 7'u64\n"
  else: result = ""

# ---- choosing the types

proc newType(g: Gen; kind: TyKind; name: string): int =
  result = g.types.len
  g.types.add Ty(kind: kind, name: name, bits: 0, signed: false, el: 0, n: 0, inner: -1, generic: -1, decl: "",
                 fields: @[])

proc baseTypes(g: Gen) =
  for bits in [64, 8, 16, 32]:
    for signed in [true, false]:
      let t = g.newType(IntT, (if signed: "int" else: "uint") & (if bits == 64 and signed: "" else: $bits))
      g.types[t].bits = bits
      g.types[t].signed = signed
  discard g.newType(FloatT, "float")
  discard g.newType(BoolT, "bool")
  discard g.newType(StrT, "string")

proc content(g: Gen; plain: bool; below: int): int =
  ## A type for a field or an element, one of the first `below`.
  result = g.rnd(below)
  for tries in 0 ..< 30:
    let k = g.kind(result)
    if g.weight(result) <= 40 and (not plain or g.isScalar(result)) and k != TabT: return result
    result = g.rnd(below)
  result = 0

proc addFields(g: Gen; t, count, branch: int; plain: bool) =
  for i in 0 ..< count:
    let name = "f" & $g.types[t].fields.len
    let ty = g.content(plain, t)
    g.types[t].fields.add Field(name: name, ty: ty, branch: branch)

proc find(g: Gen; name: string): int =
  result = NoType
  for i in 0 ..< g.types.len:
    if g.types[i].name == name: result = i

proc container(g: Gen; kind: TyKind; el, n: int): int =
  ## The type with this element, a new one if there is none.
  var name = ""
  case kind
  of ArrT: name = "array[" & $n & ", " & g.spell(el) & "]"
  of SeqT: name = "seq[" & g.spell(el) & "]"
  of TabT: name = "Table[int, " & g.spell(el) & "]"
  of OwnT: name = "Owned[" & g.spell(el) & "]"
  else: name = "set[" & g.spell(el) & "]"
  result = g.find(name)
  if result < 0:
    result = g.newType(kind, name)
    g.types[result].el = el
    g.types[result].n = n

proc anyContainer(g: Gen; kind: TyKind) = discard g.container(kind, g.content(false, g.types.len), 2 + g.rnd(4))

proc distinctType(g: Gen) =
  let el = g.content(false, g.types.len)
  if g.kind(el) in {IntT, StrT, SeqT, ObjT, HookT}:
    let t = g.newType(DistT, "D" & $g.types.len)
    g.types[t].el = el

proc instance(g: Gen; id: int; shapes: seq[int]; decl: string) =
  let args = [g.content(false, g.types.len), g.content(false, g.types.len)]
  let name = "G" & $id & "[" & g.spell(args[0]) & ", " & g.spell(args[1]) & "]"
  if g.find(name) >= 0: return
  var fields: seq[Field] = @[]
  for i in 0 ..< shapes.len:
    let k = shapes[i]
    let ty = if k < 2: args[k] elif k < 4: g.container(SeqT, args[k - 2], 0) else: g.container(ArrT, args[0], 3)
    fields.add Field(name: "f" & $i, ty: ty, branch: -1)
  let t = g.newType(ObjT, name)
  g.types[t].generic = id
  g.types[t].fields = fields
  g.types[t].decl = decl

proc genericType(g: Gen) =
  let id = g.types.len
  var shapes = @[0, 1]
  for i in 0 ..< g.rnd(3): shapes.add g.rnd(5)
  g.instance id, shapes, genericDecl(id, shapes)
  g.instance id, shapes, ""

proc refType(g: Gen) =
  let extra = g.content(false, g.types.len)
  let t = g.newType(RefT, "R" & $g.types.len)
  g.addFields(t, 2 + g.rnd(3), -1, false)
  if g.chance(35) and g.has("method"):
    g.types[t].n = 1 + g.rnd(2)
    g.types[t].el = extra

proc randomType(g: Gen) =
  let id = $g.types.len
  case g.rnd(17)
  of 0, 1: g.addFields(g.newType(ObjT, "P" & id), 2 + g.rnd(4), -1, true)
  of 2, 3: g.addFields(g.newType(ObjT, "O" & id), 2 + g.rnd(3), -1, false)
  of 4, 5: g.anyContainer SeqT
  of 6: g.anyContainer ArrT
  of 7:
    if g.has("table"): g.anyContainer TabT
  of 9, 10:
    if g.has("distinct"): g.distinctType
  of 11, 12:
    if g.has("generic"): g.genericType
  of 13:
    if g.has("hook") and g.has("generic"):
      let el = g.content(false, g.types.len)
      if g.hasDefault(el): discard g.container(OwnT, el, 0)
  of 8:
    let a = g.content(false, g.types.len)
    let b = g.content(false, g.types.len)
    let name = "(" & g.spell(a) & ", " & g.spell(b) & ")"
    if g.find(name) < 0:
      let t = g.newType(TupT, name)
      g.types[t].fields = @[Field(name: "", ty: a, branch: -1), Field(name: "", ty: b, branch: -1)]
  else:
    if g.has("ref"): g.refType

proc variantType(g: Gen; enumTy: int) =
  let t = g.newType(CaseT, "V" & $g.types.len)
  g.types[t].el = enumTy
  if g.chance(50): g.addFields(t, 1, -1, false)
  let n = g.types[enumTy].n
  if g.chance(50): g.types[t].inner = g.rnd(n)
  for i in 0 ..< (if g.types[t].inner >= 0: 2 * n else: n): g.addFields(t, 1 + g.rnd(2), i, false)

proc chooseTypes*(g: Gen) =
  g.baseTypes
  let e = g.newType(EnumT, "E0")
  g.types[e].n = 2 + g.rnd(4)
  discard g.container(SetT, e, 0)
  if g.has("hook"): discard g.newType(HookT, "H0")
  discard g.container(SeqT, 0, 0)
  for i in 0 ..< 2 + g.rnd(3): g.randomType
  if g.has("variant"): g.variantType(e)
  if g.has("ref"): g.refType
  for i in 0 ..< 3 + g.rnd(4): g.randomType

proc prelude*(g: Gen): string =
  ## Helpers and types. `Imports` has to stand in front.
  result = Helpers
  if g.has("generic") and g.has("hook"): result.add OwnedDecl
  for t in 0 ..< g.types.len:
    let d = g.declare(t)
    if d.len > 0: result.add "\n" & d
