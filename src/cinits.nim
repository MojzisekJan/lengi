## Initial values with braces. `cparse.nim` reads `{1, .x = 2, [3] = 4}` as it is written, here the values find their
## elements and fields. Braces may be missing: `int a[2][2] = {1, 2, 3, 4}`.

import ctokens, cunit, cnodes

proc slotOf(u: CUnit; rec: NodeId; at: int64; token: int): NodeId =
  ## The `SlotN` with this number in a `RecordN`, a new one if there is none. They are in order. A union has only the
  ## last one.
  let first = u.nodes[int(rec)].a
  if first != 0'i32 and u.nodes[int(first)].val != at and u.isUnionType(u.typeOf(rec)):
    u.nodes[int(rec)].a = 0'i32
    u.nodes[int(rec)].d = 0'i32
  var before = 0'i32
  let last = u.nodes[int(rec)].d
  var n = u.nodes[int(rec)].a
  if last != 0'i32 and u.nodes[int(last)].val < at:
    before = last
    n = 0'i32
  while n != 0'i32 and u.nodes[int(n)].val < at:
    before = n
    n = u.nodes[int(n)].next
  if n != 0'i32 and u.nodes[int(n)].val == at: return n
  result = u.add(SlotN, NoType, token, val = at)
  u.nodes[int(result)].next = n
  if before == 0'i32: u.nodes[int(rec)].a = result
  else: u.nodes[int(before)].next = result
  if n == 0'i32: u.nodes[int(rec)].d = result

proc setSlot(u: CUnit; rec: NodeId; at: int64; value: NodeId; token: int) =
  let slot = u.slotOf(rec, at, token)
  u.nodes[int(slot)].a = value

proc finishRecord(u: CUnit; rec: NodeId) =
  ## What the values need is known now.
  var n = u.nodes[int(rec)].a
  while n != 0'i32:
    let v = u.nodes[int(u.nodes[int(n)].a)]
    if v.emits: u.nodes[int(rec)].emits = true
    if v.calls: u.nodes[int(rec)].calls = true
    n = u.nodes[int(n)].next

proc isTextFor(u: CUnit; typ: TypeId; value: NodeId): bool =
  ## A text as the value of an array of characters.
  result = false
  if u.kindOf(typ) == ArrayC and u.nodeKind(value) in {TextN, WideTextN}:
    let elem = u.elemOf(typ)
    result = u.kindOf(elem) == IntC and u.sizeOf(elem) == u.sizeOf(u.elemOf(u.typeOf(value)))

proc fill(u: CUnit; rec: NodeId; typ: TypeId; first: NodeId; isBraced: bool; start: int64; most: var int64): NodeId

proc valueFor(u: CUnit; typ: var TypeId; raw: NodeId): NodeId =
  ## `raw` is a `ListN` or an expression. An array without a length gets one.
  let token = int(u.nodes[int(raw)].token)
  if u.isTextFor(typ, raw):
    if u.countOf(typ) < 0: typ = u.arrayOf(u.elemOf(typ), u.countOf(u.typeOf(raw)))
    return raw
  if u.nodeKind(raw) != ListN:
    if u.kindOf(typ) == ArrayC:
      if u.nodeKind(raw) == CompoundN or u.nodeKind(raw) == NameN: return raw
      u.fail "a value for an array", token
      return raw
    let v = u.value(raw)
    if u.isWide(typ) and u.isNumber(v):      # also outside of functions
      result = u.add(RecordN, u.plain(typ), token)
      let x = u.nodes[int(v)].val
      let sign = if u.isSigned(u.typeOf(v)) and x < 0'i64: -1'i64 else: 0'i64
      u.setSlot result, 0'i64, u.numberNode(x, UlongT, token), token
      u.setSlot result, 1'i64, u.numberNode(sign, UlongT, token), token
      u.finishRecord result
      return
    return u.assignable(raw, typ, token)
  let items = u.nodes[int(raw)].a
  if u.kindOf(typ) notin {ArrayC, RecordC, VectorC} or u.isWide(typ):
    if items == 0'i32: return u.convert(u.numberNode(0'i64, IntT, token), u.plain(typ), token)
    return u.valueFor(typ, u.nodes[int(items)].a)
  if items != 0'i32 and u.nodes[int(items)].next == 0'i32 and u.isTextFor(typ, u.nodes[int(items)].a):
    return u.valueFor(typ, u.nodes[int(items)].a)
  result = u.add(RecordN, typ, token)
  var most = 0'i64
  discard u.fill(result, typ, items, true, 0'i64, most)
  u.finishRecord result
  if u.kindOf(typ) == ArrayC and u.countOf(typ) < 0:
    typ = u.arrayOf(u.elemOf(typ), int(most))
    u.nodes[int(result)].typ = typ

proc slotType(u: CUnit; typ: TypeId; at: int64): TypeId =
  if u.kindOf(typ) == RecordC: u.fieldAt(typ, int(at)).typ else: u.elemOf(typ)

proc slotCount(u: CUnit; typ: TypeId): int64 =
  case u.kindOf(typ)
  of RecordC: int64(u.fieldCount(typ))
  of ArrayC: (if u.countOf(typ) < 0: high(int64) else: int64(u.countOf(typ)))
  else: int64(u.countOf(typ))

proc subRecord(u: CUnit; rec: NodeId; at: int64; typ: TypeId; token: int): NodeId =
  ## The `RecordN` in this slot, a new one if there is another value or none.
  let slot = u.slotOf(rec, at, token)
  result = u.nodes[int(slot)].a
  if result == 0'i32 or u.nodeKind(result) != RecordN:
    result = u.add(RecordN, typ, token)
    u.nodes[int(slot)].a = result

proc findField(u: CUnit; typ: TypeId; word: int32; path: var seq[int64]): bool =
  ## Also in members without a name, the outermost first.
  result = false
  for i in 0 ..< u.fieldCount(typ):
    let f = u.fieldAt(typ, i)
    if f.word == word:
      path.add int64(i)
      return true
    if f.word == 0'i32 and u.kindOf(f.typ) == RecordC:
      path.add int64(i)
      if u.findField(f.typ, word, path): return true
      discard path.pop()

proc isWhole(u: CUnit; typ: TypeId; value: NodeId): bool =
  ## The value is for the whole element, not for its first part.
  if u.nodeKind(value) == ListN or u.isTextFor(typ, value) or u.isWide(typ): return true
  case u.kindOf(typ)
  of RecordC: result = u.plain(u.typeOf(value)) == u.plain(typ)
  of VectorC: result = u.kindOf(u.typeOf(value)) == VectorC
  of ArrayC: result = false
  else: result = true

proc place(u: CUnit; rec: NodeId; typ: TypeId; at: int64; item: NodeId; designator: NodeId): NodeId =
  ## Sets one element from the item, and more from the next ones if braces are missing. Gives the first item that is
  ## left. `designator` is the next one of the item, or 0.
  let token = int(u.nodes[int(item)].token)
  var t = u.slotType(typ, at)
  let value = u.nodes[int(item)].a
  if designator != 0'i32:
    # `.a.b = 1`: the next values go on behind `b`
    let sub = u.subRecord(rec, at, t, token)
    var path: seq[int64] = @[]
    if u.nodeKind(designator) == FieldD:
      if u.kindOf(t) != RecordC or not u.findField(t, int32(u.nodes[int(designator)].val), path):
        u.fail "no member " & u.text(int32(u.nodes[int(designator)].val)), token
        return 0'i32
    elif u.kindOf(t) == ArrayC: path.add u.nodes[int(designator)].val
    else:
      u.fail "an index for something that is no array", token
      return 0'i32
    var inner = sub
    for i in 0 ..< path.len - 1:
      let next = u.slotType(t, path[i])
      inner = u.subRecord(inner, path[i], next, token)
      t = next
    let last = path[path.len - 1]
    result = u.place(inner, t, last, item, u.nodes[int(designator)].next)
    var most = 0'i64
    if result != 0'i32 and u.nodes[int(result)].b == 0'i32:
      result = u.fill(inner, t, result, false, last + 1'i64, most)
    u.finishRecord inner
    u.finishRecord sub
  elif u.isWhole(t, value):
    u.setSlot rec, at, u.valueFor(t, value), token
    result = u.nodes[int(item)].next
  else:
    let sub = u.subRecord(rec, at, t, token)
    var most = 0'i64
    result = u.fill(sub, t, item, false, 0'i64, most)
    u.finishRecord sub
    if result == item: result = u.nodes[int(item)].next     # an empty struct

proc fill(u: CUnit; rec: NodeId; typ: TypeId; first: NodeId; isBraced: bool; start: int64; most: var int64): NodeId =
  ## The elements from `start` get the items. Without braces it ends at the last element or at a designator, which
  ## belongs to the list around it. `most` becomes the number of elements.
  let isUnion = u.isUnionType(typ)
  let count = if isUnion: min(u.slotCount(typ), 1'i64) else: u.slotCount(typ)
  var at = start
  result = first
  while result != 0'i32 and not u.failed:
    let designator = u.nodes[int(result)].b
    var rest = 0'i32
    var last = -1'i64
    if designator != 0'i32:
      if not isBraced: return
      rest = u.nodes[int(designator)].next
      let v = u.nodes[int(designator)].val
      if u.nodeKind(designator) == IndexD:
        at = v
        last = u.nodes[int(u.nodes[int(designator)].c)].val
        if u.kindOf(typ) notin {ArrayC, VectorC} or v < 0'i64 or last >= u.slotCount(typ):
          u.fail "an index outside of the array", int(u.nodes[int(result)].token)
          return
      else:
        var path: seq[int64] = @[]
        if u.kindOf(typ) != RecordC or not u.findField(typ, int32(v), path):
          u.fail "no member " & u.text(int32(v)), int(u.nodes[int(result)].token)
          return
        at = path[0]
        if path.len > 1:      # in a member without a name
          let word = u.add(FieldD, NoType, int(u.nodes[int(result)].token), val = v)
          u.nodes[int(word)].next = rest
          rest = word
    elif at >= count:
      if not isBraced: return
      return 0'i32         # too many values, C ignores them
    let item = result
    let value = u.nodes[int(item)].a
    if last > at and (u.nodes[int(value)].emits or u.nodes[int(value)].calls):
      u.fail "a range with a value that has side effects"
    result = u.place(rec, typ, at, item, rest)
    while at < last and not u.failed:
      inc at
      result = u.place(rec, typ, at, item, rest)
    inc at
    most = max(most, at)
    if isUnion: at = count

proc initialValue*(u: CUnit; typ: var TypeId; raw: NodeId): NodeId =
  ## A `RecordN`, a text or an expression, converted to the type.
  u.valueFor(typ, raw)
