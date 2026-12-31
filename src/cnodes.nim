## The rules of C for expressions: conversions, the types of results, and constants. Every proc gets the nodes of the
## operands and gives the node of the result.

import ctokens, cunit

const
  # the values of `AtomicN`, see `Atomics` in ctoleng.nim
  AtomicLoadC* = 0
  AtomicStoreC* = 1
  AtomicExchangeC* = 2
  AtomicFetchAddC* = 3
  AtomicFetchSubC* = 4
  AtomicFetchAndC* = 5
  AtomicFetchOrC* = 6
  AtomicFetchXorC* = 7
  AtomicAddFetchC* = 8
  AtomicSubFetchC* = 9
  AtomicTestAndSetC* = 10
  AtomicClearC* = 11
  AtomicFenceC* = 12
  AcquireOrder* = 2'i64
  ReleaseOrder* = 3'i64
  SequentialOrder* = 5'i64    ## `__ATOMIC_SEQ_CST`

proc wrapped*(u: CUnit; v: int64; t: TypeId): int64 =
  ## The value as an integer type keeps it, extended to 64 bits.
  if u.kindOf(t) == BoolC: return int64(ord(v != 0'i64))
  let signed = u.isSigned(t)
  case u.sizeOf(t)
  of 1: result = if signed: int64(cast[int8](v)) else: v and 0xff'i64
  of 2: result = if signed: int64(cast[int16](v)) else: v and 0xffff'i64
  of 4: result = if signed: int64(cast[int32](v)) else: v and 0xffffffff'i64
  else: result = v

proc real*(u: CUnit; n: NodeId): float64 = cast[float64](u.nodes[int(n)].val)

proc realNode*(u: CUnit; v: float64; typ: TypeId; token: int): NodeId =
  let x = if u.sizeOf(typ) == 4: float64(float32(v)) else: v
  u.add(RealN, typ, token, val = cast[int64](x))

proc describe*(u: CUnit; t: TypeId): string =
  case u.kindOf(t)
  of OddC: u.text(u.types[int(u.plain(t))].word)
  of VectorC: "vector types"
  else: "this type"

proc oddOperand(u: CUnit; t: TypeId): bool = u.kindOf(t) in {OddC, VectorC}

proc fitsLong(v: float64): bool = v >= -9223372036854775808.0 and v < 9223372036854775808.0

proc wideConversion(u: CUnit; n: NodeId; typ: TypeId; token: int): NodeId
proc sameBits(u: CUnit; n: NodeId; typ: TypeId; token: int): NodeId

proc convert*(u: CUnit; n: NodeId; typ: TypeId; token: int): NodeId =
  ## A cast, explicit or not. Constants are converted at once.
  let source = u.typeOf(n)
  if u.plain(source) == u.plain(typ): return n
  let to = u.kindOf(typ)
  let was = u.kindOf(source)
  if (to == VectorC or was == VectorC) and u.sizeOf(source) == u.sizeOf(typ) and u.nodeKind(n) != OddN and
      (to in {VectorC, RecordC} and was in {VectorC, RecordC}) and u.scope >= 0'i32:
    return u.sameBits(n, typ, token)
  if to == VoidC: return u.add(CastN, VoidT, token, n)
  if u.nodeKind(n) == OddN and u.nodes[int(n)].a != 0'i32 and to in {IntC, BoolC, FloatC}:
    return u.convert(u.nodes[int(n)].a, typ, token)      # `((double)1.5L)`
  if oddOperand(u, source) or oddOperand(u, typ):
    if to == was and u.sizeOf(source) == u.sizeOf(typ): return u.add(CastN, typ, token, n)
    return u.oddNode(u.describe(if oddOperand(u, source): source else: typ), typ, token)
  if u.isWide(source) or u.isWide(typ): return u.wideConversion(n, typ, token)
  if to == RecordC or was == RecordC or was == VoidC:
    u.fail "a conversion between these types", token
    return n
  case u.nodeKind(n)
  of NumberN:
    let v = u.nodes[int(n)].val
    if to in {IntC, BoolC}: return u.numberNode(u.wrapped(v, typ), typ, token)
    if to == PointerC: return u.numberNode(v, typ, token)
    if to == FloatC and (v >= 0'i64 or u.isSigned(source)):       # not through a `double`, that rounds twice
      return u.realNode((if u.sizeOf(typ) == 4: float64(float32(v)) else: float64(v)), typ, token)
  of RealN:
    let v = u.real(n)
    if to == FloatC: return u.realNode(v, typ, token)
    if to == BoolC: return u.numberNode(int64(ord(v != 0.0)), typ, token)
    if to == IntC and fitsLong(v) and u.wrapped(int64(v), typ) == int64(v) and (v > -1.0 or u.isSigned(typ)):
      return u.numberNode(int64(v), typ, token)      # any other is reported when it runs
  else: discard
  result = u.add(CastN, typ, token, n)

proc list*(u: CUnit; nodes: openArray[NodeId]): NodeId =
  ## Links the nodes, the result is the first.
  result = 0'i32
  for i in countdown(nodes.len - 1, 0):
    u.nodes[int(nodes[i])].next = result
    result = nodes[i]

proc isPlace*(u: CUnit; n: NodeId): bool =
  ## An lvalue.
  u.nodeKind(n) in {NameN, DerefN, IndexN, MemberN, TextN, WideTextN, CompoundN}

proc addressOf*(u: CUnit; n: NodeId; token: int): NodeId =
  let typ = u.pointerTo(u.typeOf(n))
  let x = u.nodes[int(n)]
  if x.kind == DerefN: return u.convert(x.a, typ, token)
  if x.kind == MemberN or x.kind == IndexN:
    # `&((T*)0)->field` is a number
    var at = n
    var offset = 0'i64
    while true:
      let y = u.nodes[int(at)]
      if y.kind == MemberN:
        let f = u.fieldAt(u.typeOf(y.a), int(y.val))
        if f.width > 0:
          u.fail "the address of a bit field", token
          return n
        offset += int64(f.bit div 8)
        at = y.a
      elif y.kind == IndexN and u.isNumber(y.b):
        offset += u.nodes[int(y.b)].val * int64(u.sizeOf(y.typ))
        at = y.a
      elif y.kind == DerefN and u.isNumber(y.a): return u.numberNode(u.nodes[int(y.a)].val + offset, typ, token)
      else: break
  if not u.isPlace(n) and x.kind != OddN and u.kindOf(x.typ) != RecordC:
    u.fail "the address of a value", token
  result = u.add(AddressN, typ, token, n)

proc atomicNode*(u: CUnit; op: int; typ: TypeId; args: openArray[NodeId]; token: int; again = NoWord): NodeId =
  ## `again` computes the new value from the old one that the operation gives. `Assign`: the value that is stored.
  u.add(AtomicN, typ, token, b = u.list(args), val = int64(op), word = int32(ord(again)))

proc orderNode*(u: CUnit; token: int; order = SequentialOrder): NodeId = u.numberNode(order, IntT, token)

proc isAtomicPlace(u: CUnit; n: NodeId): bool = u.hasQualifier(u.typeOf(n), AtomicQ)

proc value*(u: CUnit; n: NodeId): NodeId =
  ## What an operand becomes when its value is used: an array is a pointer to its first element.
  let x = u.nodes[int(n)]
  case u.kindOf(x.typ)
  of ArrayC:
    let typ = u.pointerTo(u.elemOf(x.typ))
    result = if x.kind == DerefN and u.isVariableArray(x.typ): u.convert(x.a, typ, int(x.token))
             else: u.add(DecayN, typ, int(x.token), n)
  of FunctionC:
    result = if x.kind == DerefN: x.a else: u.add(AddressN, u.pointerTo(u.plain(x.typ)), int(x.token), n)
  else:
    result = n
    if isAtomicPlace(u, n) and u.isPlace(n):
      let t = u.plain(x.typ)
      if u.isScalarType(t):
        result = u.atomicNode(AtomicLoadC, t, [u.addressOf(n, int(x.token)), u.orderNode(int(x.token))], int(x.token))
      else: result = u.oddNode("an atomic struct", t, int(x.token))

proc bitWidth*(u: CUnit; n: NodeId): int =
  ## Of a bit field or of a value that has its type: `(s.bits = 1)` and `(0, s.bits)` become `int` like `s.bits`.
  let x = u.nodes[int(n)]
  case x.kind
  of MemberN: result = u.fieldAt(u.typeOf(x.a), int(x.val)).width
  of AssignN, UpdateN, StepN, ExprS: result = u.bitWidth(x.a)
  of CommaN, BlockN: result = u.bitWidth(x.b)
  else: result = 0

proc hasBitType*(u: CUnit; n: NodeId): bool =
  ## A bit field that is narrower than its type. Compilers do not agree on the type of such a value.
  let width = u.bitWidth(n)
  width > 0 and width < 8 * u.sizeOf(u.typeOf(n))

proc promotedType(u: CUnit; n: NodeId): TypeId =
  ## Integers that are smaller than `int` become `int`.
  let t = u.plain(u.typeOf(n))
  if u.kindOf(t) notin {IntC, BoolC}: return t
  let width = u.bitWidth(n)
  if width > 0 and width <= 32: return if width == 32 and not u.isSigned(t): UintT else: IntT
  if u.sizeOf(t) < 4: IntT else: t

proc promoted*(u: CUnit; n: NodeId; token: int): NodeId = u.convert(n, u.promotedType(n), token)

proc commonType(u: CUnit; a, b: NodeId): TypeId =
  ## The usual arithmetic conversions.
  let x = u.promotedType(a)
  let y = u.promotedType(b)
  if u.kindOf(x) == OddC: return x
  if u.kindOf(y) == OddC: return y
  if u.isWide(x) or u.isWide(y):
    if u.kindOf(x) == FloatC: return x
    if u.kindOf(y) == FloatC: return y
    let isUnsigned = u.isWide(x) and not u.isSigned(x) or u.isWide(y) and not u.isSigned(y)
    return if isUnsigned: Uint128T else: Int128T
  if u.kindOf(x) == FloatC or u.kindOf(y) == FloatC:
    return if u.kindOf(x) == FloatC and u.kindOf(y) == FloatC: (if u.sizeOf(x) >= u.sizeOf(y): x else: y)
           elif u.kindOf(x) == FloatC: x
           else: y
  if x == y: return x
  let xs = u.isSigned(x)
  let ys = u.isSigned(y)
  let xr = u.types[int(x)].rank
  let yr = u.types[int(y)].rank
  if xs == ys: return if xr >= yr: x else: y
  let unsignedOne = if xs: y else: x
  let signedOne = if xs: x else: y
  if u.types[int(unsignedOne)].rank >= u.types[int(signedOne)].rank: return unsignedOne
  if u.sizeOf(signedOne) > u.sizeOf(unsignedOne): return signedOne
  result = case signedOne
           of LongT: UlongT
           of LongLongT: UlongLongT
           else: UintT

proc foldInteger(u: CUnit; op: Word; x, y: int64; t: TypeId; dest: var int64): bool =
  ## Of two constants in the type of the operation. False if it has no value or an undefined one.
  let signed = u.isSigned(t)
  let bits = int64(u.sizeOf(t) * 8)
  result = true
  case op
  of Plus: dest = x + y
  of Minus: dest = x - y
  of Star: dest = x * y
  of Slash, Percent:
    if y == 0'i64 or (signed and y == -1'i64 and x == low(int64)): return false
    if signed: dest = if op == Slash: x div y else: x mod y
    else:
      let a = cast[uint64](x)
      let b = cast[uint64](y)
      dest = cast[int64](if op == Slash: a div b else: a mod b)
  of ShlW, ShrW:
    if y < 0'i64 or y >= bits: return false
    if op == ShlW: dest = x shl y
    elif signed: dest = x shr y
    else: dest = cast[int64](cast[uint64](x) shr uint64(y))
  of Amp: dest = x and y
  of Pipe: dest = x or y
  of Caret: dest = x xor y
  of Less: dest = int64(ord(if signed: x < y else: cast[uint64](x) < cast[uint64](y)))
  of LessEq: dest = int64(ord(if signed: x <= y else: cast[uint64](x) <= cast[uint64](y)))
  of Greater: dest = int64(ord(if signed: x > y else: cast[uint64](x) > cast[uint64](y)))
  of GreaterEq: dest = int64(ord(if signed: x >= y else: cast[uint64](x) >= cast[uint64](y)))
  of EqEq: dest = int64(ord(x == y))
  of NotEq: dest = int64(ord(x != y))
  else: result = false

proc foldReal(u: CUnit; op: Word; x, y: float64; typ: TypeId; token: int): NodeId =
  case op
  of Plus: u.realNode(x + y, typ, token)
  of Minus: u.realNode(x - y, typ, token)
  of Star: u.realNode(x * y, typ, token)
  of Slash: u.realNode(x / y, typ, token)
  of Less: u.numberNode(int64(ord(x < y)), IntT, token)
  of LessEq: u.numberNode(int64(ord(x <= y)), IntT, token)
  of Greater: u.numberNode(int64(ord(x > y)), IntT, token)
  of GreaterEq: u.numberNode(int64(ord(x >= y)), IntT, token)
  of EqEq: u.numberNode(int64(ord(x == y)), IntT, token)
  of NotEq: u.numberNode(int64(ord(x != y)), IntT, token)
  else: 0'i32

const Comparisons* = {Less, LessEq, Greater, GreaterEq, EqEq, NotEq}

proc binary*(u: CUnit; op: Word; left, right: NodeId; token: int): NodeId
proc wideBinary(u: CUnit; op: Word; left, right: NodeId; token: int): NodeId

proc vectorBinary(u: CUnit; op: Word; left, right: NodeId; token: int): NodeId
proc vectorUnary(u: CUnit; op: Word; operand: NodeId; token: int): NodeId

proc isNumeric(u: CUnit; n: NodeId): bool =
  u.kindOf(u.typeOf(n)) in {IntC, BoolC, FloatC, OddC} or u.isWide(u.typeOf(n))

proc sizeNode*(u: CUnit; t: TypeId; token: int): NodeId =
  ## The size of a type, also of a variable array.
  if not u.isVariableArray(t): return u.numberNode(int64(u.sizeOf(t)), UlongT, token)
  var length = u.nodes[int(u.types[int(u.plain(t))].length)]
  length.next = 0'i32
  result = u.binary(Star, u.convert(u.newNode(length), UlongT, token), u.sizeNode(u.elemOf(t), token), token)

proc pointerSum(u: CUnit; op: Word; p, i: NodeId; token: int): NodeId =
  let typ = u.plain(u.typeOf(p))
  let elem = u.elemOf(typ)
  if u.isVariableArray(elem):
    let step = u.binary(Star, u.convert(i, LongT, token), u.convert(u.sizeNode(elem, token), LongT, token), token)
    return u.convert(u.pointerSum(op, u.convert(p, CharPtrT, token), step, token), typ, token)
  if not u.isCompleteType(elem):
    u.fail "arithmetic on a pointer to an incomplete type", token
    return p
  let index = u.convert(i, LongT, token)
  if u.isNumber(p) and u.isNumber(index):
    let step = u.nodes[int(index)].val * int64(u.sizeOf(elem))
    let base = u.nodes[int(p)].val
    return u.numberNode((if op == Minus: base - step else: base + step), typ, token)
  if u.isNumber(index) and u.nodes[int(index)].val == 0'i64: return p
  result = u.add(BinaryN, typ, token, p, index, word = int32(ord(op)))

proc binary*(u: CUnit; op: Word; left, right: NodeId; token: int): NodeId =
  var a = u.value(left)
  var b = u.value(right)
  let ta = u.kindOf(u.typeOf(a))
  let tb = u.kindOf(u.typeOf(b))
  let word = int32(ord(op))
  if ta == VectorC or tb == VectorC:
    return u.vectorBinary(op, a, b, token)
  if (u.isWide(u.typeOf(a)) or u.isWide(u.typeOf(b))) and u.isNumeric(a) and u.isNumeric(b):
    return u.wideBinary(op, a, b, token)
  if ta == PointerC or tb == PointerC:
    if op in Comparisons:
      if ta == PointerC and tb != PointerC: b = u.convert(b, u.typeOf(a), token)
      elif ta != PointerC: a = u.convert(a, u.typeOf(b), token)
    elif op == Plus and ta == PointerC and tb == IntC: return u.pointerSum(op, a, b, token)
    elif op == Plus and tb == PointerC and ta == IntC: return u.pointerSum(op, b, a, token)
    elif op == Minus and ta == PointerC and tb == IntC: return u.pointerSum(op, a, b, token)
    elif op == Minus and ta == PointerC and tb == PointerC:
      let elem = u.elemOf(u.typeOf(a))
      if not u.isVariableArray(elem): return u.add(BinaryN, LongT, token, a, b, word = word)
      let bytes = u.binary(Minus, u.convert(a, CharPtrT, token), u.convert(b, CharPtrT, token), token)
      return u.binary(Slash, bytes, u.convert(u.sizeNode(elem, token), LongT, token), token)
    else:
      u.fail "this operation on pointers", token
      return a
  elif not (ta in {IntC, BoolC, FloatC, OddC} and tb in {IntC, BoolC, FloatC, OddC}):
    u.fail "an operation on these types", token
    return a
  else:
    let isShift = op in {ShlW, ShrW}
    let t = if isShift: u.promotedType(a) else: u.commonType(a, b)
    if u.kindOf(t) == OddC or (isShift and tb == OddC):
      return u.oddNode(u.describe(t), if op in Comparisons: IntT else: t, token)
    a = u.convert(a, t, token)
    b = if isShift: u.promoted(b, token) else: u.convert(b, t, token)
    if u.kindOf(t) == FloatC and op in {Percent, ShlW, ShrW, Amp, Pipe, Caret}:
      u.fail "this operation on floating-point numbers", token
      return a
    if u.isNumber(a) and u.isNumber(b):
      var v = 0'i64
      if u.foldInteger(op, u.nodes[int(a)].val, u.nodes[int(b)].val, t, v):
        return if op in Comparisons: u.numberNode(v, IntT, token) else: u.numberNode(u.wrapped(v, t), t, token)
    if u.nodeKind(a) == RealN and u.nodeKind(b) == RealN:
      let folded = u.foldReal(op, u.real(a), u.real(b), t, token)
      if folded != 0'i32: return folded
    return u.add(BinaryN, (if op in Comparisons: IntT else: t), token, a, b, word = word)
  result = u.add(BinaryN, IntT, token, a, b, word = word)

proc isTrue(u: CUnit; n: NodeId): bool =
  let x = u.nodes[int(n)]
  if x.kind == RealN: u.real(n) != 0.0 else: x.val != 0'i64

proc isConstant*(u: CUnit; n: NodeId): bool = u.nodeKind(n) in {NumberN, RealN}

proc condition*(u: CUnit; n: NodeId; token: int): NodeId =
  ## An operand that is only compared with 0.
  result = u.value(n)
  let t = u.typeOf(result)
  if u.kindOf(t) == OddC: result = u.oddNode(u.describe(t), IntT, token)
  elif u.isWide(t): result = u.convert(result, BoolT, token)
  elif not u.isScalarType(t): u.fail "a condition of this type", token

proc logic*(u: CUnit; isAnd: bool; left, right: NodeId; token: int): NodeId =
  let a = u.condition(left, token)
  let b = u.condition(right, token)
  if u.isConstant(a):
    if u.isTrue(a) != isAnd: return u.numberNode(int64(ord(not isAnd)), IntT, token)
    if u.isConstant(b): return u.numberNode(int64(ord(u.isTrue(b))), IntT, token)
  result = u.add((if isAnd: AndN else: OrN), IntT, token, a, b)

proc unary*(u: CUnit; op: Word; operand: NodeId; token: int): NodeId =
  if op == Bang:
    let a = u.condition(operand, token)
    if u.isConstant(a): return u.numberNode(int64(ord(not u.isTrue(a))), IntT, token)
    return u.add(NotN, IntT, token, a)
  let v = u.value(operand)
  let a = u.promoted(v, token)
  let t = u.plain(u.typeOf(a))
  if u.kindOf(t) == OddC: return u.oddNode(u.describe(t), t, token)
  if u.isWide(t):
    return case op
           of Plus: a
           of Minus: u.binary(Minus, u.numberNode(0'i64, IntT, token), a, token)
           else: u.binary(Caret, a, u.numberNode(-1'i64, IntT, token), token)
  if u.kindOf(t) == VectorC: return u.vectorUnary(op, a, token)
  if not u.isArithmetic(t) or (op == Tilde and u.kindOf(t) == FloatC):
    u.fail "an operation on this type", token
    return a
  if op == Plus: return a
  if u.isNumber(a):
    let x = u.nodes[int(a)].val
    return u.numberNode(u.wrapped((if op == Minus: 0'i64 - x else: not x), t), t, token)
  if u.nodeKind(a) == RealN and op == Minus: return u.realNode(-u.real(a), t, token)
  result = u.add((if op == Minus: NegN else: ComplementN), t, token, a)

proc deref*(u: CUnit; operand: NodeId; token: int): NodeId =
  let a = u.value(operand)
  let t = u.typeOf(a)
  if u.kindOf(t) != PointerC:
    u.fail "the dereference of something that is no pointer", token
    return a
  let elem = u.elemOf(t)
  if u.kindOf(elem) == FunctionC and u.nodeKind(a) == AddressN: return u.nodes[int(a)].a
  if u.nodeKind(a) == AddressN: return u.nodes[int(a)].a
  result = u.add(DerefN, elem, token, a)

proc index*(u: CUnit; left, right: NodeId; token: int): NodeId =
  if u.kindOf(u.typeOf(left)) == VectorC:
    if u.scope < 0'i32: return u.oddNode("an element of a vector", u.elemOf(u.typeOf(left)), token)
    var start = 0'i32
    let vector = if u.isPlace(left): left else: u.keep(left, token, start)
    result = u.add(IndexN, u.elemOf(u.typeOf(left)), token, vector, u.convert(u.value(right), LongT, token))
    if start != 0'i32: result = u.comma(start, result, token)
    return
  let isArray = u.kindOf(u.typeOf(left)) == ArrayC and u.nodeKind(left) notin {TextN, WideTextN} and
    not (u.isVariableArray(u.typeOf(left)) and
         (u.nodeKind(left) == DerefN or u.isVariableArray(u.elemOf(u.typeOf(left)))))
  if isArray:
    let i = u.promoted(u.value(right), token)
    if not u.isInteger(u.typeOf(i)): u.fail "an index that is no integer", token
    return u.add(IndexN, u.elemOf(u.typeOf(left)), token, left, i)
  result = u.deref(u.binary(Plus, left, right, token), token)

proc findMember(u: CUnit; obj: NodeId; word: int32; token: int): NodeId =
  let t = u.typeOf(obj)
  result = 0'i32
  let quals = u.types[int(t)].quals
  for i in 0 ..< u.fieldCount(t):
    let f = u.fieldAt(t, i)
    if f.word == word and word != 0'i32:
      return u.add(MemberN, u.qualified(f.typ, quals), token, obj, val = int64(i))
    if f.word == 0'i32 and u.kindOf(f.typ) == RecordC:
      result = u.findMember(u.add(MemberN, u.qualified(f.typ, quals), token, obj, val = int64(i)), word, token)
      if result != 0'i32: return

proc member*(u: CUnit; obj: NodeId; word: int32; token: int): NodeId =
  let t = u.typeOf(obj)
  if u.nodeKind(obj) == OddN: return u.oddNode(u.texts[int(u.nodes[int(obj)].val)], IntT, token)
  if u.kindOf(t) != RecordC or not u.isCompleteType(t):
    u.fail "the member " & u.text(word) & " of something that is no complete struct", token
    return obj
  result = u.findMember(obj, word, token)
  if result == 0'i32:
    u.fail "no member " & u.text(word), token
    result = obj

proc assignable*(u: CUnit; n: NodeId; typ: TypeId; token: int): NodeId =
  ## The value of `n` for a variable or parameter of the type.
  let v = u.value(n)
  let t = u.typeOf(v)
  if u.kindOf(t) == RecordC and u.kindOf(typ) == RecordC and not (u.isWide(t) and u.isWide(typ)):
    if u.plain(t) != u.plain(typ): u.fail "an assignment of another struct", token
    return v
  result = u.convert(v, u.plain(typ), token)

proc assign*(u: CUnit; dest, source: NodeId; token: int): NodeId =
  let t = u.typeOf(dest)
  if u.nodeKind(dest) == OddN: return u.add(CommaN, u.plain(t), token, dest, source)
  if not u.isPlace(dest) or u.kindOf(t) in {ArrayC, FunctionC}: u.fail "an assignment to a value", token
  let v = u.assignable(source, t, token)
  if u.hasQualifier(t, AtomicQ) and u.isScalarType(t):
    return u.atomicNode(AtomicStoreC, u.plain(t), [u.addressOf(dest, token), v, u.orderNode(token)], token,
                        Assign)
  result = u.add(AssignN, u.plain(t), token, dest, v)

proc comma*(u: CUnit; a, b: NodeId; token: int): NodeId
proc conditional*(u: CUnit; cond, yes, no: NodeId; token: int): NodeId

proc hiddenLocal*(u: CUnit; typ: TypeId; token: int): NameId =
  result = u.newLocal(0'i32, "value", typ, token)
  if u.scope >= 0'i32: u.blocks[int(u.scope)].hoisted.add result

proc half(u: CUnit; wide: NodeId; i: int; token: int): NodeId =
  ## The lower or the upper 64 bits.
  u.add(MemberN, UlongT, token, wide, val = int64(i))

proc call*(u: CUnit; callee: NodeId; args: seq[NodeId]; token: int): NodeId

proc helperCall*(u: CUnit; name: string; typ: TypeId; args: openArray[NodeId]; token: int): NodeId =
  ## A call of a function of clibrary.nim. Its parameters have the types of the arguments.
  var f = blankType(FunctionC, 1, 1)
  f.elem = typ
  var values: seq[NodeId] = @[]
  for a in args:
    f.params.add u.plain(u.typeOf(a))
    f.paramWords.add 0'i32
    values.add a
  let callee = u.functionNamed(wordId(u.w, name), newType(u, f), token)
  result = u.call(u.nameNode(callee, token), values, token)

proc keep*(u: CUnit; value: NodeId; token: int; start: var NodeId): NodeId =
  ## A hidden variable for a value that is used more than once. `start` gets the assignment.
  var v = u.value(value)
  if u.isConstant(v): return v
  if u.bitWidth(v) > 0: v = u.promoted(v, token)
  let n = u.newLocal(0'i32, "value", u.plain(u.typeOf(v)), token)
  u.names[int(n)].isKept = true
  if u.scope >= 0'i32: u.blocks[int(u.scope)].hoisted.add n
  let set = u.assign(u.nameNode(n, token), v, token)
  start = if start == 0'i32: set else: u.comma(start, set, token)
  result = u.nameNode(n, token)

proc wideConversion(u: CUnit; n: NodeId; typ: TypeId; token: int): NodeId =
  ## From or to an integer of 128 bits.
  let source = u.typeOf(n)
  if u.scope < 0'i32: return u.oddNode("an integer of 128 bits outside of a function", typ, token)
  var start = 0'i32
  if not u.isWide(source):
    if u.kindOf(source) notin {IntC, BoolC, FloatC}:
      u.fail "a conversion between these types", token
      return n
    let place = u.nameNode(u.hiddenLocal(u.plain(typ), token), token)
    if u.kindOf(source) == FloatC:
      let call = u.helperCall("lengi_wide_from", VoidT, [u.convert(n, DoubleT, token), u.addressOf(place, token)], token)
      return u.comma(call, place, token)
    let x = u.keep(n, token, start)
    let low = u.assign(u.half(place, 0, token), u.convert(x, UlongT, token), token)
    let isBelow = u.isSigned(source) and not (u.isNumber(x) and u.nodes[int(x)].val >= 0'i64)
    let sign = if isBelow: u.binary(ShrW, u.convert(x, LongT, token), u.numberNode(63'i64, IntT, token), token)
               else: u.numberNode(0'i64, IntT, token)
    let high = u.assign(u.half(place, 1, token), u.convert(sign, UlongT, token), token)
    start = if start == 0'i32: low else: u.comma(start, low, token)
    return u.comma(u.comma(start, high, token), place, token)
  let x = u.keep(n, token, start)
  let low = u.half(x, 0, token)
  let high = u.half(x, 1, token)
  case u.kindOf(typ)
  of RecordC:
    if not u.isWide(typ):
      u.fail "a conversion between these types", token
      return n
    result = u.deref(u.convert(u.addressOf(x, token), u.pointerTo(u.plain(typ)), token), token)
  of BoolC: result = u.convert(u.binary(Pipe, low, high, token), typ, token)
  of IntC, PointerC: result = u.convert(low, typ, token)
  of FloatC:
    let isShort = u.sizeOf(typ) == 4
    let sign = u.numberNode(int64(ord(u.isSigned(source))), IntT, token)
    result = u.helperCall(if isShort: "lengi_wide_to_float" else: "lengi_wide_to_double",
                          if isShort: FloatT else: DoubleT, [low, high, sign], token)
  else:
    u.fail "a conversion between these types", token
    return n
  if start != 0'i32: result = u.comma(start, result, token)

proc sameBits(u: CUnit; n: NodeId; typ: TypeId; token: int): NodeId =
  ## A cast between two vectors of the same size.
  var start = 0'i32
  let x = u.keep(n, token, start)
  result = u.deref(u.convert(u.addressOf(x, token), u.pointerTo(u.plain(typ)), token), token)
  if start != 0'i32: result = u.comma(start, result, token)

proc element(u: CUnit; vector: NodeId; i, token: int): NodeId =
  u.add(IndexN, u.elemOf(u.typeOf(vector)), token, vector, u.numberNode(int64(i), LongT, token))

proc vectorBinary(u: CUnit; op: Word; left, right: NodeId; token: int): NodeId =
  ## One element after the other. A number is the same for all of them.
  let isLeft = u.kindOf(u.typeOf(left)) == VectorC
  let isRight = u.kindOf(u.typeOf(right)) == VectorC
  let typ = u.plain(u.typeOf(if isLeft: left else: right))
  let count = u.countOf(typ)
  if isLeft and isRight and u.countOf(u.typeOf(right)) != count:
    u.fail "an operation on vectors of different types", token
    return left
  if u.scope < 0'i32: return u.oddNode("vector operations outside of a function", typ, token)
  let elem = u.elemOf(typ)
  var made = typ
  if op in Comparisons:
    made = u.vectorType((case u.sizeOf(elem)
                         of 1: ScharT
                         of 2: ShortT
                         of 4: IntT
                         else: LongT), u.sizeOf(typ))
  var start = 0'i32
  let a = u.keep(if isLeft: left else: u.convert(left, elem, token), token, start)
  let b = u.keep(if isRight: right else: u.convert(right, elem, token), token, start)
  let place = u.nameNode(u.hiddenLocal(made, token), token)
  for i in 0 ..< count:
    let x = if isLeft: u.element(a, i, token) else: a
    let y = if isRight: u.element(b, i, token) else: b
    var v = 0'i32
    if u.kindOf(elem) == IntC and u.isSigned(elem) and op in {Plus, Minus, Star}:     # they wrap around
      v = u.binary(op, u.convert(x, UlongT, token), u.convert(y, UlongT, token), token)
    else: v = u.binary(op, x, y, token)
    if op in Comparisons: v = u.unary(Minus, v, token)
    let set = u.assign(u.element(place, i, token), v, token)
    start = if start == 0'i32: set else: u.comma(start, set, token)
  result = u.comma(start, place, token)

proc vectorUnary(u: CUnit; op: Word; operand: NodeId; token: int): NodeId =
  let typ = u.plain(u.typeOf(operand))
  if op == Plus: return operand
  if u.scope < 0'i32: return u.oddNode("vector operations outside of a function", typ, token)
  if op == Tilde: return u.vectorBinary(Caret, operand, u.numberNode(-1'i64, IntT, token), token)
  var start = 0'i32
  let a = u.keep(operand, token, start)
  let place = u.nameNode(u.hiddenLocal(typ, token), token)
  for i in 0 ..< u.countOf(typ):
    let x = u.element(a, i, token)
    let v = if u.kindOf(u.elemOf(typ)) == FloatC: u.unary(Minus, x, token) else: u.unary(Minus, u.convert(x, UlongT, token), token)
    let set = u.assign(u.element(place, i, token), v, token)
    start = if start == 0'i32: set else: u.comma(start, set, token)
  result = u.comma(start, place, token)

proc shuffled*(u: CUnit; args: seq[NodeId]; token: int): NodeId =
  ## `__builtin_shuffle` with one or two vectors and the places of the elements.
  let typ = u.plain(u.typeOf(args[0]))
  let count = u.countOf(typ)
  var start = 0'i32
  let a = u.keep(args[0], token, start)
  let b = if args.len == 3: u.keep(args[1], token, start) else: a
  let mask = u.keep(args[args.len - 1], token, start)
  let place = u.nameNode(u.hiddenLocal(typ, token), token)
  for i in 0 ..< count:
    let at = u.keep(u.binary(Amp, u.element(mask, i, token), u.numberNode(int64(args.len - 1) * int64(count) - 1'i64, IntT, token),
                             token), token, start)
    let inner = u.binary(Amp, at, u.numberNode(int64(count) - 1'i64, IntT, token), token)
    let x = u.add(IndexN, u.elemOf(typ), token, a, u.convert(inner, LongT, token))
    let y = u.add(IndexN, u.elemOf(typ), token, b, u.convert(inner, LongT, token))
    let isFirst = u.binary(Less, at, u.numberNode(int64(count), IntT, token), token)
    let set = u.assign(u.element(place, i, token), u.conditional(isFirst, x, y, token), token)
    start = if start == 0'i32: set else: u.comma(start, set, token)
  result = u.comma(start, place, token)

proc wideBinary(u: CUnit; op: Word; left, right: NodeId; token: int): NodeId =
  ## An operation where one operand has 128 bits: `lengi_wide` does it, see wide.nim.
  let isShift = op in {ShlW, ShrW}
  if isShift and not u.isWide(u.typeOf(left)): return u.binary(op, left, u.convert(right, IntT, token), token)
  let t = if isShift: u.plain(u.typeOf(left)) else: u.commonType(left, right)
  if not u.isWide(t):
    if u.kindOf(t) == OddC: return u.oddNode(u.describe(t), if op in Comparisons: IntT else: t, token)
    return u.binary(op, u.convert(left, t, token), u.convert(right, t, token), token)
  if u.scope < 0'i32: return u.oddNode("an integer of 128 bits outside of a function", if op in Comparisons: IntT else: t, token)
  var start = 0'i32
  var a = u.keep(u.convert(left, t, token), token, start)
  var b = u.keep(u.convert(right, if isShift: Int128T else: t, token), token, start)
  if op in {Greater, LessEq}: swap a, b
  let code = case op
             of Plus: 0
             of Minus: 1
             of Star: 2
             of Slash: 3
             of Percent: 4
             of ShlW: 5
             of ShrW: 6
             of Amp: 7
             of Pipe: 8
             of Caret: 9
             of EqEq, NotEq: 10
             else: 11
  let place = u.nameNode(u.hiddenLocal(t, token), token)
  let call = u.helperCall("lengi_wide", IntT,
    [u.numberNode(int64(code), IntT, token), u.half(a, 0, token), u.half(a, 1, token), u.half(b, 0, token),
     u.half(b, 1, token), u.numberNode(int64(ord(u.isSigned(t))), IntT, token),
     u.addressOf(u.half(place, 0, token), token), u.addressOf(u.half(place, 1, token), token)], token)
  result = if op in {NotEq, LessEq, GreaterEq}: u.unary(Bang, call, token)
           elif op in Comparisons: call
           else: u.comma(call, place, token)
  if start != 0'i32: result = u.comma(start, result, token)

proc alignOfPlace(u: CUnit; n: NodeId): int =
  ## Lower than that of its type inside of a packed struct.
  let x = u.nodes[int(n)]
  result = u.alignOf(x.typ)
  if x.kind == MemberN or x.kind == IndexN: result = min(result, u.alignOfPlace(x.a))

proc wideUpdate(u: CUnit; op: Word; dest, right: NodeId; isPost: bool; token: int): NodeId =
  ## `dest op= right` where one of the two has 128 bits. The value comes first, then the place is read.
  var start = 0'i32
  let r = u.keep(right, token, start)
  let target = u.pointerTo(u.alignedType(u.typeOf(dest), u.alignOfPlace(dest)))
  let address = u.keep(u.convert(u.addressOf(dest, token), target, token), token, start)
  let place = u.deref(address, token)
  let old = if isPost: u.keep(place, token, start) else: place
  result = u.assign(place, u.binary(op, old, r, token), token)
  if start != 0'i32: result = u.comma(start, result, token)
  if isPost: result = u.comma(result, old, token)

proc emptyBlock(u: CUnit; token: int; first = 0'i32): NodeId =
  u.blocks.add Block(parent: u.scope, vars: @[], hoisted: @[])
  result = u.add(BlockS, NoType, token, first, val = int64(u.blocks.len - 1))

proc swapUpdate(u: CUnit; op: Word; dest, right: NodeId; isPost: bool; token: int): NodeId =
  ## `dest op= right` for an `_Atomic` variable, when no single operation does it: computes the new value until nobody
  ## has changed the old one meanwhile.
  let t = u.plain(u.typeOf(dest))
  if u.scope < 0'i32 or u.isWide(t) or not u.isScalarType(t):
    return u.oddNode("this assignment to an _Atomic variable", t, token)
  # a float is compared by its bits
  let raw = if u.kindOf(t) != FloatC: t elif u.sizeOf(t) == 4: UintT else: UlongT
  var start = 0'i32
  let place = u.keep(u.convert(u.addressOf(dest, token), u.pointerTo(raw), token), token, start)
  let r = u.keep(right, token, start)
  let old = u.nameNode(u.hiddenLocal(raw, token), token)
  let now = u.nameNode(u.hiddenLocal(raw, token), token)
  let oldPlace = u.addressOf(old, token)
  let oldValue = u.deref(u.convert(oldPlace, u.pointerTo(t), token), token)
  let newValue = u.deref(u.convert(u.addressOf(now, token), u.pointerTo(t), token), token)
  let order = u.orderNode(token)
  let load = u.assign(old, u.atomicNode(AtomicLoadC, raw, [place, order], token), token)
  start = if start == 0'i32: load else: u.comma(start, load, token)
  let compute = u.assign(newValue, u.binary(op, oldValue, r, token), token)
  let args = [u.newNode(u.nodes[int(place)]), u.newNode(u.nodes[int(oldPlace)]), u.newNode(u.nodes[int(now)]),
              u.numberNode(0'i64, BoolT, token), u.orderNode(token), u.orderNode(token)]
  let swap = u.add(CompareSwapN, BoolT, token, b = u.list(args))
  let again = u.comma(compute, u.unary(Bang, swap, token), token)
  let loop = u.add(DoS, NoType, token, again, u.emptyBlock(token))
  start = u.comma(start, u.add(BlockN, VoidT, token, u.emptyBlock(token, loop)), token)
  result = u.comma(start, u.newNode(u.nodes[int(if isPost: oldValue else: newValue)]), token)

proc update*(u: CUnit; op: Word; dest, right: NodeId; token: int): NodeId =
  ## `dest op= right`. The operation is `a op b` in its common type, its first operand is filled in later: a `NameN`
  ## with the number 0 stands for the old value.
  let t = u.typeOf(dest)
  let r = u.value(right)
  if u.hasQualifier(t, AtomicQ):
    let place = u.addressOf(dest, token)
    let plain = u.plain(t)
    if u.kindOf(plain) != IntC or not u.isInteger(u.typeOf(r)) or op notin {Plus, Minus, Amp, Pipe, Caret}:
      return u.swapUpdate(op, dest, r, false, token)
    let v = u.convert(r, plain, token)
    let order = u.orderNode(token)
    case op
    of Plus: return u.atomicNode(AtomicAddFetchC, plain, [place, v, order], token)
    of Minus: return u.atomicNode(AtomicSubFetchC, plain, [place, v, order], token)
    of Amp: return u.atomicNode(AtomicFetchAndC, plain, [place, v, order], token, op)
    of Pipe: return u.atomicNode(AtomicFetchOrC, plain, [place, v, order], token, op)
    else: return u.atomicNode(AtomicFetchXorC, plain, [place, v, order], token, op)
  if not u.isPlace(dest) and u.nodeKind(dest) != OddN: u.fail "an assignment to a value", token
  if (u.isWide(t) or u.isWide(u.typeOf(r))) and u.nodeKind(dest) != OddN and u.isNumeric(dest):
    return u.wideUpdate(op, dest, r, false, token)
  if u.kindOf(t) == VectorC: return u.assign(dest, u.binary(op, dest, right, token), token)
  if u.nodes[int(r)].emits or u.nodes[int(r)].calls:
    # like GCC: the value first, then the place is read
    var start = 0'i32
    let kept = u.keep(r, token, start)
    return u.comma(start, u.update(op, dest, kept, token), token)
  # a copy of the place stands for the old value, it has the same type and width
  let old = u.newNode(u.nodes[int(dest)])
  u.nodes[int(old)].next = 0'i32
  let now = u.convert(u.binary(op, old, r, token), u.plain(t), token)
  result = u.add(UpdateN, u.plain(t), token, dest, now, old)

proc step*(u: CUnit; op: Word; dest: NodeId; isPost: bool; token: int): NodeId =
  let one = u.numberNode(1'i64, IntT, token)
  let t = u.typeOf(dest)
  if u.hasQualifier(t, AtomicQ) and isPost:
    if u.kindOf(t) != IntC: return u.swapUpdate(op, dest, one, true, token)
    return u.atomicNode((if op == Plus: AtomicFetchAddC else: AtomicFetchSubC), u.plain(t),
                        [u.addressOf(dest, token), u.convert(one, u.plain(t), token), u.orderNode(token)], token)
  if isPost and u.isWide(t): return u.wideUpdate(op, dest, one, true, token)
  result = u.update(op, dest, one, token)
  if isPost and u.nodeKind(result) == UpdateN:
    u.nodes[int(result)].kind = StepN

proc isNullPointer(u: CUnit; n: NodeId): bool =
  let x = u.nodes[int(n)]
  x.kind == NumberN and x.val == 0'i64 and (u.isInteger(x.typ) or u.plain(x.typ) == VoidPtrT)

proc conditional*(u: CUnit; cond, yes, no: NodeId; token: int): NodeId =
  let c = u.condition(cond, token)
  var a = u.value(yes)
  var b = u.value(no)
  let ka = u.kindOf(u.typeOf(a))
  let kb = u.kindOf(u.typeOf(b))
  var typ = u.plain(u.typeOf(a))
  if ka == VoidC or kb == VoidC: typ = VoidT
  elif u.isNumeric(a) and u.isNumeric(b): typ = u.commonType(a, b)
  elif ka == PointerC and kb == PointerC:
    if u.isNullPointer(a): typ = u.plain(u.typeOf(b))
    elif not u.isNullPointer(b):
      let x = u.elemOf(u.typeOf(a))
      let y = u.elemOf(u.typeOf(b))
      let quals = u.types[int(x)].quals + u.types[int(y)].quals
      typ = u.pointerTo(u.qualified((if u.kindOf(y) == VoidC: y else: x), quals))
  elif ka != PointerC and kb == PointerC: typ = u.plain(u.typeOf(b))
  elif ka in {RecordC, VectorC} and (ka != kb or typ != u.plain(u.typeOf(b))):
    u.fail "a choice between two types", token
    return a
  if typ != VoidT:
    a = u.convert(a, typ, token)
    b = u.convert(b, typ, token)
  if u.isConstant(c): return if u.isTrue(c): a else: b
  result = u.add(CondN, typ, token, c, a, b)

proc isTrueConstant*(u: CUnit; n: NodeId): bool = u.isConstant(n) and u.isTrue(n)

proc comma*(u: CUnit; a, b: NodeId; token: int): NodeId =
  let v = u.value(b)
  result = u.add(CommaN, u.plain(u.typeOf(v)), token, a, v)

proc sameTypes(u: CUnit; a, b: seq[TypeId]): bool

proc sameType*(u: CUnit; a, b: TypeId; ignoreQualifiers = true): bool =
  ## Compatible types, for `_Generic` and for a second declaration.
  if not ignoreQualifiers and u.types[int(a)].quals != u.types[int(b)].quals: return false
  let x = u.plain(a)
  let y = u.plain(b)
  if x == y: return true
  if u.kindOf(x) != u.kindOf(y): return false
  case u.kindOf(x)
  of IntC:       # an enum and its integer type
    let f = addr u.types[int(x)]
    let g = addr u.types[int(y)]
    result = (x <= UlongLongT or y <= UlongLongT) and f.rank == g.rank and f.signed == g.signed and
      f.plainChar == g.plainChar
  of PointerC: result = u.sameType(u.elemOf(x), u.elemOf(y), false)
  of ArrayC:
    result = u.sameType(u.elemOf(x), u.elemOf(y), false) and
      (u.countOf(x) == u.countOf(y) or u.countOf(x) < 0 or u.countOf(y) < 0)
  of FunctionC:
    let f = addr u.types[int(x)]
    let g = addr u.types[int(y)]
    result = u.sameType(f.elem, g.elem) and
      (not f.hasPrototype or not g.hasPrototype or (f.isVariadic == g.isVariadic and u.sameTypes(f.params, g.params)))
  else: result = false

proc sameTypes(u: CUnit; a, b: seq[TypeId]): bool =
  if a.len != b.len: return false
  for i in 0 ..< a.len:
    if not u.sameType(a[i], b[i]): return false
  result = true

proc copied(u: CUnit; v: NodeId; token: int): NodeId =
  ## The address of a copy. A struct is given this way as a variable argument, `va_arg` knows it. The 1 marks it.
  let t = u.plain(u.typeOf(v))
  let n = u.newLocal(0'i32, "argument", t, token)
  if u.scope >= 0'i32: u.blocks[int(u.scope)].hoisted.add n
  result = u.add(AddressN, u.pointerTo(t), token, u.add(CompoundN, t, token, v, val = int64(n)), val = 1'i64)

proc call*(u: CUnit; callee: NodeId; args: seq[NodeId]; token: int): NodeId =
  var f = u.value(callee)
  if u.kindOf(u.typeOf(f)) != PointerC or u.kindOf(u.elemOf(u.typeOf(f))) != FunctionC:
    u.fail "a call of something that is no function", token
    return f
  let t = int(u.plain(u.elemOf(u.typeOf(f))))      # not a copy or an address, new types may follow
  let count = u.types[t].params.len
  if args.len < count or (args.len > count and u.types[t].hasPrototype and not u.types[t].isVariadic):
    u.fail "a call with " & $args.len & " arguments for " & $count & " parameters", token
    return f
  var values: seq[NodeId] = @[]
  for i in 0 ..< args.len:
    let place = int(u.nodes[int(args[i])].token)
    var v = u.value(args[i])
    if i < count: v = u.assignable(v, u.types[t].params[i], place)
    elif u.kindOf(u.typeOf(v)) == FloatC: v = u.convert(v, DoubleT, place)
    elif u.kindOf(u.typeOf(v)) == RecordC and u.types[t].isVariadic: v = u.copied(v, place)
    else: v = u.promoted(v, place)
    if u.nodes[int(v)].next != 0'i32 or u.nodeKind(v) == NumberN: v = u.newNode(u.nodes[int(v)])
    values.add v
  if not u.types[t].hasPrototype and u.nodeKind(u.nodes[int(f)].a) != NameN:
    # a pointer to a function without a prototype gets the types of the arguments
    var made = u.types[t]
    for v in values: made.params.add u.typeOf(v)
    made.plain = NoType
    f = u.convert(f, u.pointerTo(newType(u, made)), token)
  result = u.add(CallN, u.plain(u.types[t].elem), token, f, u.list(values))
