## The layout of structs and unions of a C file, with the rules of `layout.nim`.

import "../compiler/src/lib" / nifcore
import layout, cunit

type
  RawField* = object
    ## A member as it is declared.
    word*: int32       ## 0 without a name
    typ*: TypeId
    width*: int        ## of a bit field, else -1
    align*: int        ## asked for, or 0
    packed*: bool

proc placeBitField(u: CUnit; p: var Placer; raw: RawField; packed: bool; pack: int): int =
  ## Its first bit, by the rules of GCC. With `#pragma pack` a bit field continues after the previous one also across a
  ## border of its type, and its type counts for the alignment of the struct up to the number of the pragma.
  let unit = u.sizeOf(raw.typ) * 8
  let own = u.alignOf(raw.typ)
  let asked = if pack > 0: min(raw.align, pack) else: raw.align
  result = if p.isUnion: 0 else: p.bits
  if raw.width == 0:       # the next member begins in a new unit
    p.bits = max(p.bits, roundUp(result, max(unit, raw.align * 8)))
    return
  if asked > 0: result = roundUp(result, asked * 8)
  if not packed and pack == 0 and result mod unit + raw.width > unit: result = roundUp(result, unit)
  if raw.word != 0'i32: p.align = max(p.align, max(asked, if pack > 0: min(own, pack) elif packed: 1 else: own))
  p.bits = max(p.bits, result + raw.width)

proc placeFields*(u: CUnit; typ: TypeId; fields: seq[RawField]; packed: bool; align, pack: int) =
  ## Completes the type. `align` is what the struct asks for, `pack` the largest alignment of a member or 0.
  let t = int(u.plain(typ))
  var p = Placer(bits: 0, align: 1, isUnion: u.isUnionType(typ))
  for raw in fields:
    let isPacked = packed or raw.packed
    var f = CField(word: raw.word, typ: raw.typ, bit: 0, width: 0, sym: SymId(0))
    if raw.width >= 0:
      if not u.isInteger(raw.typ) or raw.width > u.sizeOf(raw.typ) * 8:
        u.fail "this bit field"
        return
      f.bit = u.placeBitField(p, raw, isPacked, pack)
      f.width = raw.width
      if raw.word == 0'i32: continue
    else:
      if not u.isCompleteType(raw.typ) and u.kindOf(raw.typ) != ArrayC or u.kindOf(raw.typ) in {VoidC, FunctionC} or
          u.isVariableArray(raw.typ):
        u.fail "a member of an incomplete type"
        return
      var a = max(if isPacked: 1 else: u.alignOf(raw.typ), raw.align)
      if pack > 0: a = min(a, pack)
      f.bit = place(p, u.sizeOf(raw.typ), a) * 8
    f.sym = newSym(u, if raw.word != 0'i32: u.text(raw.word) else: "member")
    u.types[t].fields.add f
  p.align = max(p.align, align)
  u.types[t].size = finish(p)
  u.types[t].align = p.align
  u.types[t].isComplete = true

proc vectorOf*(u: CUnit; elem: TypeId; size: int): TypeId =
  ## `__attribute__((vector_size(16)))`
  if u.sizeOf(elem) <= 0 or size mod u.sizeOf(elem) != 0 or not u.isArithmetic(elem):
    u.fail "this vector type"
    return elem
  var t = blankType(VectorC, size, size)
  t.elem = u.plain(elem)
  t.count = size div u.sizeOf(elem)
  result = newType(u, t)
