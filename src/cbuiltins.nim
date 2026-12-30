## The built-in functions of GCC: `__builtin_`, `__atomic_` and `__sync_`, and `__c11_atomic_` of Clang. Those that are functions of the C library
## with another name become calls of these, the others become expressions.

import std / [tables, strutils]
import ctokens, cunit, cnodes, cvectors

const
  # result and parameters: v void, p void*, c char*, s size_t, i int, u unsigned, l long, L long long, U unsigned long
  # long, d double, f float
  Library = [
    ("memcpy", "ppps"), ("memmove", "ppps"), ("memset", "ppis"), ("memcmp", "ipps"), ("memchr", "ppis"),
    ("strlen", "sc"), ("strcmp", "icc"), ("strncmp", "iccs"), ("strcpy", "ccc"), ("strncpy", "cccs"),
    ("strcat", "ccc"), ("strncat", "cccs"), ("strchr", "cci"), ("strrchr", "cci"), ("strstr", "ccc"),
    ("strspn", "scc"), ("strcspn", "scc"), ("strpbrk", "ccc"), ("strdup", "cc"), ("strndup", "ccs"),
    ("malloc", "ps"), ("calloc", "pss"), ("realloc", "pps"), ("free", "vp"), ("abort", "v"), ("exit", "vi"),
    ("puts", "ic"), ("putchar", "ii"), ("abs", "ii"), ("labs", "ll"), ("llabs", "LL"),
    ("isalpha", "ii"), ("isdigit", "ii"), ("isalnum", "ii"), ("isspace", "ii"), ("isupper", "ii"), ("islower", "ii"),
    ("isprint", "ii"), ("ispunct", "ii"), ("isxdigit", "ii"), ("iscntrl", "ii"), ("isgraph", "ii"), ("isblank", "ii"),
    ("tolower", "ii"), ("toupper", "ii"),
    ("fabs", "dd"), ("fabsf", "ff"), ("sqrt", "dd"), ("sqrtf", "ff"), ("floor", "dd"), ("floorf", "ff"),
    ("ceil", "dd"), ("ceilf", "ff"), ("trunc", "dd"), ("truncf", "ff"), ("round", "dd"), ("roundf", "ff"),
    ("sin", "dd"), ("sinf", "ff"), ("cos", "dd"), ("cosf", "ff"), ("tan", "dd"), ("tanf", "ff"), ("exp", "dd"),
    ("expf", "ff"), ("log", "dd"), ("logf", "ff"), ("log2", "dd"), ("log10", "dd"), ("pow", "ddd"), ("powf", "fff"),
    ("fmod", "ddd"), ("fmodf", "fff"), ("atan2", "ddd"), ("atan2f", "fff"), ("hypot", "ddd"), ("copysign", "ddd"),
    ("asin", "dd"), ("acos", "dd"), ("atan", "dd"), ("sinh", "dd"), ("cosh", "dd"), ("tanh", "dd"),
    # lengi knows these with their prefix
    ("__builtin_clz", "iu"), ("__builtin_clzll", "iU"), ("__builtin_ctz", "iu"), ("__builtin_ctzll", "iU"),
    ("__builtin_ffs", "ii"), ("__builtin_ffsl", "il"), ("__builtin_ffsll", "iL"),
    ("__builtin_parity", "iu"), ("__builtin_parityl", "is"), ("__builtin_parityll", "iU"),
    ("__builtin_popcount", "iu"), ("__builtin_popcountll", "iU")]
  Formatted = [("printf", "ic"), ("fprintf", "ipc"), ("sprintf", "icc"), ("snprintf", "icsc")]    # and more arguments

proc typeOfLetter(c: char): TypeId =
  case c
  of 'p': VoidPtrT
  of 'c': CharPtrT
  of 's', 'U': (if c == 's': UlongT else: UlongLongT)
  of 'i': IntT
  of 'u': UintT
  of 'l': LongT
  of 'L': LongLongT
  of 'd': DoubleT
  of 'f': FloatT
  else: VoidT

proc signatureType(u: CUnit; letters: string; isVariadic: bool): TypeId =
  var t = blankType(FunctionC, 1, 1)
  t.elem = typeOfLetter(letters[0])
  for i in 1 ..< letters.len:
    t.params.add typeOfLetter(letters[i])
    t.paramWords.add 0'i32
  t.isVariadic = isVariadic
  result = newType(u, t)

proc libraryCall(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## 0 for a name that is not in the lists.
  var letters = ""
  var isVariadic = false
  for (known, sig) in items(Library):
    if known == name: letters = sig
  for (known, sig) in items(Formatted):
    if known == name:
      letters = sig
      isVariadic = true
  if letters.len == 0: return 0'i32
  let f = u.functionNamed(wordId(u.w, name), u.signatureType(letters, isVariadic), token)
  result = u.call(u.nameNode(f, token), args, token)

proc isBuiltin*(name: string): bool =
  name.startsWith("__builtin_") or name.startsWith("__atomic_") or name.startsWith("__sync_") or name.startsWith("__c11_atomic_")

proc vaList*(u: CUnit; list: NodeId; token: int): NodeId =
  ## A `va_list` as the address of its record.
  result = u.value(list)
  if u.kindOf(u.typeOf(result)) != PointerC or u.plain(u.elemOf(u.typeOf(result))) != VaRecordT:
    u.fail "something that is no va_list", token

proc after(u: CUnit; start, value: NodeId; token: int): NodeId =
  if start == 0'i32: value else: u.comma(start, value, token)

proc number(u: CUnit; v: int64; token: int): NodeId = u.numberNode(v, IntT, token)

proc infinity(u: CUnit; typ: TypeId; token: int): NodeId = u.realNode(Inf, typ, token)

proc floatTest(u: CUnit; name: string; arg: NodeId; token: int): NodeId =
  var start = 0'i32
  let x = u.keep(arg, token, start)
  let inf = u.infinity(DoubleT, token)
  let isUp = u.binary(EqEq, x, inf, token)
  let isDown = u.binary(EqEq, x, u.unary(Minus, inf, token), token)
  let r = case name
          of "isnan": u.binary(NotEq, x, x, token)
          of "isinf": u.logic(false, isUp, isDown, token)
          of "isinf_sign": u.binary(Minus, isUp, isDown, token)
          else: u.binary(Less, u.libraryCall("fabs", @[x], token), inf, token)      # isfinite
  result = u.after(start, r, token)

proc fitsIn(u: CUnit; n: NodeId; wide: TypeId): bool =
  ## Every value of the operand, or the constant itself.
  let t = u.plain(u.typeOf(n))
  if u.isNumber(n): return u.nodes[int(n)].val >= 0'i64 or u.isSigned(t) == u.isSigned(wide)
  if u.isSigned(wide): u.isSigned(t) or u.sizeOf(t) < 8 else: not u.isSigned(t)

proc isBelow(u: CUnit; n: NodeId; token: int): NodeId =
  if u.isSigned(u.plain(u.typeOf(n))): u.binary(Less, n, u.number(0'i64, token), token) else: u.number(0'i64, token)

proc mixedOverflow(u: CUnit; op: Word; args: seq[NodeId]; t: TypeId; token: int): NodeId =
  ## For all types: `lengi_overflow` in clibrary.nim computes with signs and sizes.
  let n = u.newLocal(0'i32, "result", UlongT, token)
  if u.scope >= 0'i32: u.blocks[int(u.scope)].hoisted.add n
  var start = 0'i32
  let x = u.keep(u.value(args[0]), token, start)
  let y = u.keep(u.value(args[1]), token, start)
  let place = u.keep(args[2], token, start)
  var f = blankType(FunctionC, 1, 1)
  f.elem = IntT
  f.params = @[IntT, UlongT, IntT, UlongT, IntT, IntT, IntT, u.pointerTo(UlongT)]
  for i in 0 ..< f.params.len: f.paramWords.add 0'i32
  let callee = u.functionNamed(wordId(u.w, "lengi_overflow"), newType(u, f), token)
  let code = case op
             of Plus: 0'i64
             of Minus: 1'i64
             else: 2'i64
  let flag = u.keep(u.call(u.nameNode(callee, token), @[u.number(code, token), u.convert(x, UlongT, token),
    u.isBelow(x, token), u.convert(y, UlongT, token), u.isBelow(y, token), u.number(int64(8 * u.sizeOf(t)), token),
    u.number(int64(ord(u.isSigned(t))), token), u.addressOf(u.nameNode(n, token), token)], token), token, start)
  start = u.comma(start, u.assign(u.deref(place, token), u.convert(u.nameNode(n, token), t, token), token), token)
  result = u.comma(start, flag, token)

proc wideOverflow(u: CUnit; op: Word; args: seq[NodeId]; t: TypeId; token: int): NodeId =
  ## With 64 bits, if a result that does not fit in them does not fit in the type `t` either.
  let a = u.value(args[0])
  let b = u.value(args[1])
  var wide = NoType
  if (u.sizeOf(t) < 8 or u.isSigned(t)) and u.fitsIn(a, LongT) and u.fitsIn(b, LongT): wide = LongT
  elif u.fitsIn(a, UlongT) and u.fitsIn(b, UlongT) and (op != Minus or not u.isSigned(t)): wide = UlongT
  if wide == NoType: return u.mixedOverflow(op, args, t, token)
  let n = u.newLocal(0'i32, "result", wide, token)
  if u.scope >= 0'i32: u.blocks[int(u.scope)].hoisted.add n
  var start = 0'i32
  let x = u.keep(a, token, start)
  let y = u.keep(b, token, start)
  let place = u.keep(args[2], token, start)
  let flag = u.keep(u.add(OverflowN, IntT, token, u.convert(x, wide, token), u.convert(y, wide, token),
                          u.addressOf(u.nameNode(n, token), token), word = int32(ord(op))), token, start)
  start = u.comma(start, u.assign(u.deref(place, token), u.convert(u.nameNode(n, token), t, token), token), token)
  let kept = u.convert(u.nameNode(n, token), t, token)
  let isOther = u.binary(NotEq, u.convert(kept, wide, token), u.nameNode(n, token), token)
  result = u.logic(false, flag, isOther, token)
  if wide == UlongT and u.isSigned(t):
    result = u.logic(false, result, u.binary(Less, kept, u.numberNode(0'i64, IntT, token), token), token)
  result = u.comma(start, result, token)

proc overflow(u: CUnit; op: Word; args: seq[NodeId]; token: int): NodeId =
  ## `__builtin_add_overflow` and so on. The operation has to fit into the type of the result.
  let place = u.value(args[2])
  let t = u.plain(u.elemOf(u.typeOf(place)))
  if u.isWide(t) or u.isWide(u.typeOf(args[0])) or u.isWide(u.typeOf(args[1])):
    return u.oddNode("a check for overflow with 128 bits", IntT, token)
  var operands: seq[NodeId] = @[]
  for i in 0 .. 1:
    let v = u.value(args[i])
    let s = u.plain(u.typeOf(v))
    let fits = u.isNumber(v) and u.wrapped(u.nodes[int(v)].val, t) == u.nodes[int(v)].val and
      (u.isSigned(s) == u.isSigned(t) or u.nodes[int(v)].val >= 0'i64)
    let isSame = u.sizeOf(s) == u.sizeOf(t) and u.isSigned(s) == u.isSigned(t)
    let isSmaller = u.sizeOf(s) < u.sizeOf(t) and (u.isSigned(t) or not u.isSigned(s))
    if not (fits or isSame or isSmaller): return u.wideOverflow(op, args, t, token)
    operands.add u.convert(v, t, token)
  result = u.add(OverflowN, IntT, token, operands[0], operands[1], place, word = int32(ord(op)))

proc overflowOf(name: string): Word =
  ## `add_overflow`, `saddll_overflow` and so on.
  if not name.endsWith("_overflow"): NoWord
  elif name.contains("add"): Plus
  elif name.contains("sub"): Minus
  elif name.contains("mul"): Star
  else: NoWord

proc bitCall(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## The variants with `l` have 64 bits too.
  result = 0'i32
  var base = name
  while base.len > 0 and base[base.len - 1] == 'l': base.setLen base.len - 1
  let isLong = base.len < name.len
  let ending = if isLong: "ll" else: ""
  case base
  of "clz", "ctz", "popcount": result = u.libraryCall("__builtin_" & base & ending, args, token)
  of "parity":
    result = u.binary(Amp, u.libraryCall("__builtin_popcount" & ending, args, token), u.number(1'i64, token), token)
  of "ffs":
    var start = 0'i32
    let x = u.keep(args[0], token, start)
    let place = u.binary(Plus, u.libraryCall("__builtin_ctz" & ending, @[x], token), u.number(1'i64, token), token)
    result = u.after(start, u.conditional(x, place, u.number(0'i64, token), token), token)
  else: discard

proc swapCall(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  let t = case name
          of "bswap16": UshortT
          of "bswap32": UintT
          else: UlongT
  var f = blankType(FunctionC, 1, 1)
  f.elem = t
  f.params.add t
  f.paramWords.add 0'i32
  let n = u.functionNamed(wordId(u.w, "__builtin_" & name), newType(u, f), token)
  result = u.call(u.nameNode(n, token), args, token)

proc compared(name: string): Word =
  case name
  of "isgreater": Greater
  of "isgreaterequal": GreaterEq
  of "isless": Less
  of "islessequal": LessEq
  else: NoWord

proc stackBlock(u: CUnit; size: NodeId; token: int): NodeId =
  ## `alloca`. `lengi_alloca` in clibrary.nim adds the block to a list, which the function frees at its end.
  if u.allocas == 0'i32: u.allocas = u.newLocal(0'i32, "allocas", VoidPtrT, token)
  var f = blankType(FunctionC, 1, 1)
  f.elem = VoidPtrT
  f.params = @[u.pointerTo(VoidPtrT), UlongT]
  f.paramWords = @[0'i32, 0'i32]
  let n = u.functionNamed(wordId(u.w, "lengi_alloca"), newType(u, f), token)
  result = u.call(u.nameNode(n, token), @[u.addressOf(u.nameNode(u.allocas, token), token), size], token)

proc vectorOfName(u: CUnit; name: string): TypeId =
  u.vectorType((case name
                of "V16qi": CharT
                of "V8hi": ShortT
                of "V4si": IntT
                of "V2di": LongLongT
                of "V4sf": FloatT
                else: DoubleT), 16)

proc vectorCall(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## A function of `cvectors.nim`. The name has no prefix.
  if name in ["mfence", "sfence", "lfence"]:
    let order = if name == "mfence": SequentialOrder elif name == "sfence": ReleaseOrder else: AcquireOrder
    return u.atomicNode(AtomicFenceC, VoidT, [u.orderNode(token, order)], token)
  if name == "clflush": return u.convert(u.value(args[0]), VoidT, token)
  if not hasVectorCall(name): return 0'i32
  var values: seq[NodeId] = @[]
  for a in args:
    let v = u.value(a)
    let t = u.typeOf(v)
    values.add(case u.kindOf(t)
               of PointerC: u.convert(v, VoidPtrT, token)
               of IntC, BoolC: u.convert(v, (if u.sizeOf(t) == 8: LongT else: IntT), token)
               else: v)
  let made = vectorResult(name)
  let typ = case made
            of "": u.plain(u.typeOf(values[0]))
            of "int": IntT
            of "long": LongT
            of "void": VoidT
            else: u.vectorOfName(made)
  result = u.helperCall("lengi_" & name, typ, values, token)

proc isUsualNan(text: string; bits: int): bool =
  ## The number in the text sets the lowest `bits` of the fraction. macOS has "0x7fc00000" for `NAN`, where all of them are 0.
  let isHex = text.startsWith("0x") or text.startsWith("0X")
  var v = 0'u64
  for i in (if isHex: 2 else: 0) ..< text.len:
    let c = text[i]
    let digit = case c
      of '0'..'9': ord(c) - ord('0')
      of 'a'..'f': ord(c) - ord('a') + 10
      of 'A'..'F': ord(c) - ord('A') + 10
      else: 16
    let base = if isHex: 16 elif text[0] == '0': 8 else: 10
    if digit >= base: return false
    v = v * uint64(base) + uint64(digit)
  result = (v and ((1'u64 shl uint64(bits)) - 1'u64)) == 0'u64

proc plainBuiltin(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## Those with the prefix `__builtin_`, which `name` does not have.
  result = 0'i32
  case name
  of "expect", "expect_with_probability", "assume_aligned":
    if args.len >= 1: result = u.convert(u.value(args[0]), (if name == "assume_aligned": VoidPtrT else: LongT), token)
    if args.len >= 2 and u.nodes[int(args[1])].emits: result = u.oddNode("this second argument of " & name, LongT, token)
  of "constant_p": result = u.number(int64(ord(u.isConstant(u.value(args[0])) or u.nodeKind(args[0]) == TextN)), token)
  of "unreachable": result = u.add(UnreachableN, VoidT, token)
  of "trap": result = u.libraryCall("abort", args, token)
  of "prefetch", "cpu_init", "ia32_pause", "va_end":
    result = u.numberNode(0'i64, IntT, token)
    for a in args: result = u.comma(u.convert(u.value(a), VoidT, token), result, token)
    result = u.convert(result, VoidT, token)
  of "cpu_supports", "cpu_is": result = u.number(0'i64, token)
  of "object_size", "dynamic_object_size":
    if args.len == 2 and u.isNumber(args[1]):
      result = u.numberNode((if u.nodes[int(args[1])].val < 2'i64: -1'i64 else: 0'i64), UlongT, token)
  of "huge_val", "inf": result = u.infinity(DoubleT, token)
  of "huge_valf", "inff": result = u.infinity(FloatT, token)
  of "nan", "nanf":
    if args.len == 1 and u.nodeKind(args[0]) == TextN and
        isUsualNan(u.texts[int(u.nodes[int(args[0])].val)], (if name == "nan": 51 else: 22)):
      result = u.realNode(NaN, (if name == "nan": DoubleT else: FloatT), token)
  of "isnanf", "isinff", "isfinitef": result = u.floatTest(name.substr(0, name.len - 2), args[0], token)
  of "alloca": result = u.stackBlock(args[0], token)
  of "isnan", "isinf", "isinf_sign", "isfinite": result = u.floatTest(name, args[0], token)
  of "signbit", "signbitf", "signbitl":
    let one = u.realNode(1.0, DoubleT, token)
    result = u.binary(Less, u.libraryCall("copysign", @[one, args[0]], token), u.realNode(0.0, DoubleT, token), token)
  of "copysignf": result = u.convert(u.libraryCall("copysign", args, token), FloatT, token)
  of "isunordered":
    var start = 0'i32
    let a = u.keep(args[0], token, start)
    let b = u.keep(args[1], token, start)
    result = u.after(start, u.logic(false, u.binary(NotEq, a, a, token), u.binary(NotEq, b, b, token), token), token)
  of "islessgreater":
    var start = 0'i32
    let a = u.keep(args[0], token, start)
    let b = u.keep(args[1], token, start)
    result = u.after(start, u.logic(false, u.binary(Less, a, b, token), u.binary(Greater, a, b, token), token), token)
  of "isnormal":
    var start = 0'i32
    let x = u.keep(args[0], token, start)
    let size = u.libraryCall("fabs", @[x], token)
    let least = if u.sizeOf(u.typeOf(x)) == 4: 1.1754943508222875e-38 else: 2.2250738585072014e-308
    result = u.after(start, u.logic(true, u.binary(GreaterEq, size, u.realNode(least, DoubleT, token), token),
                                    u.binary(Less, size, u.infinity(DoubleT, token), token), token), token)
  of "fpclassify":
    # the arguments before the value are the results for NaN, infinite, normal, subnormal and zero
    var start = 0'i32
    let x = u.keep(args[5], token, start)
    let size = u.libraryCall("fabs", @[x], token)
    let least = if u.sizeOf(u.typeOf(x)) == 4: 1.1754943508222875e-38 else: 2.2250738585072014e-308
    let isZero = u.binary(EqEq, x, u.realNode(0.0, DoubleT, token), token)
    let isSmall = u.binary(Less, size, u.realNode(least, DoubleT, token), token)
    let isInfinite = u.binary(EqEq, size, u.infinity(DoubleT, token), token)
    result = u.conditional(isSmall, args[3], args[2], token)
    result = u.conditional(isZero, args[4], result, token)
    result = u.conditional(isInfinite, args[1], result, token)
    result = u.conditional(u.binary(NotEq, x, x, token), args[0], result, token)
    result = u.after(start, result, token)
  of "isgreater", "isgreaterequal", "isless", "islessequal":
    result = u.binary(compared(name), args[0], args[1], token)
  of "va_start", "c23_va_start": result = u.add(VaStartN, VoidT, token, u.vaList(args[0], token))
  of "va_copy":
    result = u.convert(u.assign(u.deref(u.vaList(args[0], token), token), u.deref(u.vaList(args[1], token), token),
                                token), VoidT, token)
  of "shuffle": result = u.shuffled(args, token)
  of "bswap16", "bswap32", "bswap64": result = u.swapCall(name, args, token)
  else:
    let op = overflowOf(name)
    if op != NoWord and args.len == 3: result = u.overflow(op, args, token)
    if name.startsWith("ia32_") and args.len > 0 or name.endsWith("fence"): result = u.vectorCall(name.substr(5), args, token)
    if result == 0'i32 and args.len == 1: result = u.bitCall(name, args, token)
    if result == 0'i32: result = u.libraryCall(name, args, token)

# Atomic operations

proc atomicType(u: CUnit; place: NodeId): TypeId = u.plain(u.elemOf(u.typeOf(place)))

proc orderIn(u: CUnit; args: seq[NodeId]; i, token: int): NodeId =
  ## The memory order that an argument gives. The numbers are the same as in lengi.
  if i < args.len: u.convert(u.value(args[i]), IntT, token) else: u.orderNode(token)

proc exchange(u: CUnit; place, value, order: NodeId; token: int): NodeId =
  let t = u.atomicType(place)
  u.atomicNode(AtomicExchangeC, t, [place, u.convert(u.value(value), t, token), order], token)

proc compareSwap(u: CUnit; place, expected, value: NodeId; args: seq[NodeId]; token: int): NodeId =
  ## `expected` is an address. The result is a `_Bool`. The arguments from the fourth on say whether it is the weak kind,
  ## and the orders.
  let t = u.atomicType(place)
  let weak = if args.len > 3: u.convert(u.value(args[3]), BoolT, token) else: u.numberNode(0'i64, BoolT, token)
  let args = [place, expected, u.convert(u.value(value), t, token), weak, u.orderIn(args, 4, token),
              u.orderIn(args, 5, token)]
  result = u.add(CompareSwapN, BoolT, token, b = u.list(args))

proc oldSwap(u: CUnit; place, expected, value: NodeId; givesOld: bool; token: int): NodeId =
  ## `__sync_val_compare_and_swap` and `__sync_bool_compare_and_swap`.
  let t = u.atomicType(place)
  let n = u.newLocal(0'i32, "expected", t, token)
  if u.scope >= 0'i32: u.blocks[int(u.scope)].hoisted.add n
  let start = u.assign(u.nameNode(n, token), expected, token)
  let swap = u.compareSwap(place, u.addressOf(u.nameNode(n, token), token), value, @[], token)
  result = u.comma(start, swap, token)
  if givesOld: result = u.comma(result, u.nameNode(n, token), token)

proc operationNamed(name: string): Word =
  case name
  of "add": Plus
  of "sub": Minus
  of "and": Amp
  of "or": Pipe
  of "xor": Caret
  else: NoWord

proc combine(u: CUnit; op: Word; givesNew: bool; place, value, order: NodeId; token: int): NodeId =
  let t = u.atomicType(place)
  let v = u.convert(u.value(value), t, token)
  let code = case op
             of Plus: (if givesNew: AtomicAddFetchC else: AtomicFetchAddC)
             of Minus: (if givesNew: AtomicSubFetchC else: AtomicFetchSubC)
             of Amp: AtomicFetchAndC
             of Pipe: AtomicFetchOrC
             else: AtomicFetchXorC
  result = u.atomicNode(code, t, [place, v, order], token,
                        (if givesNew and op in {Amp, Pipe, Caret}: op else: NoWord))

proc atomicCall(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## Without the prefix `__atomic_`.
  result = 0'i32
  case name
  of "thread_fence": return u.atomicNode(AtomicFenceC, VoidT, [u.orderIn(args, 0, token)], token)
  of "signal_fence": return u.numberNode(0'i64, VoidT, token)
  of "always_lock_free", "is_lock_free":
    let size = u.value(args[0])
    return u.number(int64(ord(not u.isNumber(size) or u.nodes[int(size)].val in [1'i64, 2'i64, 4'i64, 8'i64])), token)
  else: discard
  let place = u.value(args[0])
  if u.kindOf(u.typeOf(place)) != PointerC: return
  let t = u.atomicType(place)
  let flag = u.convert(place, VoidPtrT, token)
  if name == "test_and_set": return u.atomicNode(AtomicTestAndSetC, BoolT, [flag, u.orderIn(args, 1, token)], token)
  if name == "clear": return u.atomicNode(AtomicClearC, VoidT, [flag, u.orderIn(args, 1, token)], token)
  if not u.isScalarType(t): return u.oddNode("an atomic operation on " & u.describe(t), t, token)
  let load = u.atomicNode(AtomicLoadC, t, [place, u.orderIn(args, (if name == "load": 2 else: 1), token)], token)
  case name
  of "load_n": result = load
  of "load": result = u.convert(u.assign(u.deref(args[1], token), load, token), VoidT, token)
  of "store_n", "store":
    let v = if name == "store": u.deref(args[1], token) else: args[1]
    let value = u.convert(u.value(v), t, token)
    result = u.atomicNode(AtomicStoreC, VoidT, [place, value, u.orderIn(args, 2, token)], token)
  of "exchange_n": result = u.exchange(place, args[1], u.orderIn(args, 2, token), token)
  of "exchange":
    let old = u.exchange(place, u.deref(args[1], token), u.orderIn(args, 3, token), token)
    result = u.convert(u.assign(u.deref(args[2], token), old, token), VoidT, token)
  of "compare_exchange_n": result = u.compareSwap(place, u.value(args[1]), args[2], args, token)
  of "compare_exchange": result = u.compareSwap(place, u.value(args[1]), u.deref(args[2], token), args, token)
  else:
    let line = name.find('_')
    if line > 0:
      let first = name.substr(0, line - 1)
      let givesNew = first != "fetch"
      let op = operationNamed(if givesNew: first else: name.substr(line + 1))
      if op != NoWord: result = u.combine(op, givesNew, place, args[1], u.orderIn(args, 2, token), token)

proc firstValue(u: CUnit; place, value: NodeId; token: int): NodeId =
  ## `atomic_init` is no atomic operation.
  let p = u.value(place)
  if u.kindOf(u.typeOf(p)) != PointerC: return 0'i32
  let t = u.atomicType(p)
  if not u.isScalarType(t): return u.oddNode("an atomic operation on " & u.describe(t), t, token)
  result = u.add(AssignN, t, token, u.deref(p, token), u.convert(u.value(value), t, token))
  result = u.convert(result, VoidT, token)

proc c11Call(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## Without the prefix `__c11_atomic_`. The header stdatomic.h of Clang has these.
  case name
  of "load", "exchange": result = u.atomicCall(name & "_n", args, token)
  of "store": result = u.atomicCall("store_n", args, token)
  of "init": result = u.firstValue(args[0], args[1], token)
  of "compare_exchange_strong", "compare_exchange_weak":
    result = 0'i32
    if args.len == 5:
      let weak = u.numberNode(int64(ord(name == "compare_exchange_weak")), BoolT, token)
      result = u.atomicCall("compare_exchange_n", @[args[0], args[1], args[2], weak, args[3], args[4]], token)
  else:
    let place = if args.len > 0: u.typeOf(u.value(args[0])) else: IntT
    if u.kindOf(place) == PointerC and u.kindOf(u.elemOf(place)) == PointerC: result = 0'i32     # it counts in elements
    else: result = u.atomicCall(name, args, token)

proc syncCall(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## Without the prefix `__sync_`.
  result = 0'i32
  if name == "synchronize": return u.atomicNode(AtomicFenceC, VoidT, [u.orderNode(token)], token)
  let place = u.value(args[0])
  if u.kindOf(u.typeOf(place)) != PointerC: return
  let t = u.atomicType(place)
  if not u.isScalarType(t): return
  case name
  of "bool_compare_and_swap": result = u.oldSwap(place, args[1], args[2], false, token)
  of "val_compare_and_swap": result = u.oldSwap(place, args[1], args[2], true, token)
  of "lock_test_and_set": result = u.exchange(place, args[1], u.orderNode(token, AcquireOrder), token)
  of "lock_release":
    let zero = u.convert(u.number(0'i64, token), t, token)
    result = u.atomicNode(AtomicStoreC, VoidT, [place, zero, u.orderNode(token, ReleaseOrder)], token)
  else:
    if name.startsWith("fetch_and_"):
      let op = operationNamed(name.substr("fetch_and_".len))
      if op != NoWord: result = u.combine(op, false, place, args[1], u.orderNode(token), token)
    elif name.endsWith("_and_fetch"):
      let op = operationNamed(name.substr(0, name.len - 1 - "_and_fetch".len))
      if op != NoWord: result = u.combine(op, true, place, args[1], u.orderNode(token), token)

proc leastArguments(name: string): int =
  ## Of the functions that look at their arguments here. A file that compiles gives enough.
  const One = ["constant_p", "alloca", "isnan", "isinf", "isfinite", "isinf_sign", "isnanf", "isinff", "isfinitef",
               "isnormal", "signbit", "signbitf", "signbitl", "va_start", "c23_va_start"]
  if name.startsWith("__builtin_"):
    let known = name.substr("__builtin_".len)
    if known == "va_copy" or known.startsWith("isless") or known.startsWith("isgreater") or known == "isunordered": 2
    elif known in One: 1
    elif known == "fpclassify": 6
    else: 0
  elif name.contains("synchronize") or name.endsWith("_fence"): 0
  elif name.contains("compare_") or name == "__atomic_exchange": 3
  elif name in ["__sync_lock_release", "__atomic_load_n", "__atomic_clear", "__atomic_test_and_set",
                "__c11_atomic_load"] or
      name.endsWith("_lock_free"): 1
  else: 2

proc builtinCall*(u: CUnit; name: string; args: seq[NodeId]; token: int): NodeId =
  ## 0 for one that is not known.
  if args.len < leastArguments(name): return 0'i32
  if name.startsWith("__atomic_"): result = u.atomicCall(name.substr("__atomic_".len), args, token)
  elif name.startsWith("__c11_atomic_"): result = u.c11Call(name.substr("__c11_atomic_".len), args, token)
  elif name.startsWith("__sync_"): result = u.syncCall(name.substr("__sync_".len), args, token)
  elif name.startsWith("__builtin_"): result = u.plainBuiltin(name.substr("__builtin_".len), args, token)
  else: result = 0'i32
