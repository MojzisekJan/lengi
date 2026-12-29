## Arithmetic on the values of registers, with the results of the compiled program. Only `a * b + c` differs between the
## systems, see `FusesProducts` in `platform.nim`.

import platform, values, code, cmath

proc canonical*(bits: uint64; size: int): uint64 =
  ## As a register holds an integer of this many bytes. `size` is negative for an unsigned type.
  case size
  of 1: result = cast[uint64](int64(cast[int8](bits)))
  of 2: result = cast[uint64](int64(cast[int16](bits)))
  of 4: result = cast[uint64](int64(cast[int32](bits)))
  of -1: result = bits and 0xff'u64
  of -2: result = bits and 0xffff'u64
  of -4: result = bits and 0xffffffff'u64
  else: result = bits

proc floatOp*(k: FloatOp; x, y: Scalar; size: int16): Scalar =
  if size == 4'i16:
    let a = asF32(x)
    let b = asF32(y)
    case k
    of FAdd: result = ofF32(a + b)
    of FSub: result = ofF32(a - b)
    of FMul: result = ofF32(a * b)
    of FDiv: result = ofF32(a / b)
    of FNeg: result = Scalar(bits: x.bits xor 0x80000000'u64, prov: NoAlloc, init: true)
    of FEq: result = number(ord(a == b))
    of FNe: result = number(ord(not (a == b)))
    of FLt: result = number(ord(a < b))
    of FLe: result = number(ord(a <= b))
  else:
    let a = asF64(x)
    let b = asF64(y)
    case k
    of FAdd: result = ofF64(a + b)
    of FSub: result = ofF64(a - b)
    of FMul: result = ofF64(a * b)
    of FDiv: result = ofF64(a / b)
    of FNeg: result = Scalar(bits: x.bits xor 0x8000000000000000'u64, prov: NoAlloc, init: true)
    of FEq: result = number(ord(a == b))
    of FNe: result = number(ord(not (a == b)))
    of FLt: result = number(ord(a < b))
    of FLe: result = number(ord(a <= b))

proc fused*(x, y, z: Scalar; signs: uint8; size: int16): Scalar =
  ## x * y + z, see `OpFuse`.
  if size == 4'i16:
    let a = if (signs and 1'u8) != 0'u8: -asF32(x) else: asF32(x)
    let c = if (signs and 2'u8) != 0'u8: -asF32(z) else: asF32(z)
    result = ofF32(hostFmaf(a, asF32(y), c))
  else:
    let a = if (signs and 1'u8) != 0'u8: -asF64(x) else: asF64(x)
    let c = if (signs and 2'u8) != 0'u8: -asF64(z) else: asF64(z)
    result = ofF64(hostFma(a, asF64(y), c))

proc asFloat(v: Scalar; size: int16): float64 =
  if size == 4'i16: float64(asF32(v)) else: asF64(v)

proc conversionProblem*(v: Scalar; size: int16; to: int64): string =
  ## Of a float to an integer of `to` bytes, negative: unsigned. "" if the integer can hold the value. C cuts off the
  ## fraction before it looks at the range.
  let x = asFloat(v, size)
  let bits = 8'i64 * abs(to)
  let half = float64(1'u64 shl uint64(bits - 1'i64))
  let fits = if to < 0'i64: x > -1.0 and x < 2.0 * half
             else: x < half and (x >= -half or x > -half - 1.0)
  result = if fits: ""
           else: "conversion of " & $x & " to " & (if to < 0'i64: "an unsigned" else: "a signed") & " integer of " &
             $bits & " bits, which cannot hold it"

proc truncated(x: float64): uint64 =
  ## `x` fits into a signed or an unsigned integer of 64 bits.
  const Half = 9223372036854775808.0
  if x >= Half: cast[uint64](int64(x - Half)) xor 0x8000000000000000'u64
  else: cast[uint64](int64(x))

proc floatConv*(k: FloatConv; v: Scalar; size: int16; to: int64): Scalar =
  let i = cast[int64](v.bits)
  case k
  of IntToF64: result = ofF64(float64(i))
  of IntToF32: result = ofF32(float32(i))
  of UIntToF64: result = ofF64(float64(v.bits))
  of UIntToF32: result = ofF32(float32(v.bits))
  of F32ToF64: result = ofF64(float64(asF32(v)))
  of F64ToF32: result = ofF32(float32(asF64(v)))
  of FloatToInt:   # after `conversionProblem`
    result = Scalar(bits: canonical(truncated(asFloat(v, size)), int(to)), prov: NoAlloc, init: true)

proc mulHigh(a, b: uint64): uint64 =
  ## The upper half of the product.
  let al = a and 0xffffffff'u64
  let ah = a shr 32'u64
  let bl = b and 0xffffffff'u64
  let bh = b shr 32'u64
  let mid = ah * bl + ((al * bl) shr 32'u64)
  let mid2 = al * bh + (mid and 0xffffffff'u64)
  result = ah * bh + (mid shr 32'u64) + (mid2 shr 32'u64)

proc signedMulOverflows(a, b: int64): bool =
  let x = if a < 0'i64: 0'u64 - cast[uint64](a) else: cast[uint64](a)
  let y = if b < 0'i64: 0'u64 - cast[uint64](b) else: cast[uint64](b)
  let lowPart = x * y
  let limit = if (a < 0'i64) != (b < 0'i64): 0x8000000000000000'u64 else: 0x7fffffffffffffff'u64
  result = mulHigh(x, y) != 0'u64 or lowPart > limit

proc wraps(k: OvfOp; x, y, r: int64): bool =
  ## `r` is the lower half of the exact result of a signed operation on 64 bits.
  case k
  of OvfAdd: ((x xor r) and (y xor r)) < 0'i64
  of OvfSub: ((x xor y) and (x xor r)) < 0'i64
  else: signedMulOverflows(x, y)

proc wrapsUnsigned(k: OvfOp; a, b, r: uint64): bool =
  case k
  of OvfAdd: r < a
  of OvfSub: a < b
  else: mulHigh(a, b) != 0'u64

proc checkedDivision(k: OvfOp; a, b: uint64; size: int; overflow: var bool): uint64 =
  let x = cast[int64](a)
  let y = cast[int64](b)
  let smallest = low(int64) shr (64'i64 - 8'i64 * int64(abs(size)))
  overflow = b == 0'u64 or (size > 0 and y == -1'i64 and x == smallest)
  if overflow: result = if b == 0'u64 or k == OvfMod: 0'u64 else: a
  elif size < 0: result = if k == OvfDiv: a div b else: a mod b
  else: result = cast[uint64](if k == OvfDiv: x div y else: x mod y)

proc checkedOp*(k: OvfOp; a, b: uint64; size: int; overflow: var bool): uint64 =
  ## `size` is negative for unsigned types.
  var exact = 0'u64
  case k
  of OvfAdd: exact = a + b
  of OvfSub: exact = a - b
  of OvfMul: exact = a * b
  of OvfDiv, OvfMod: return checkedDivision(k, a, b, size, overflow)
  result = canonical(exact, size)
  if abs(size) < 8: overflow = result != exact
  elif size > 0: overflow = wraps(k, cast[int64](a), cast[int64](b), cast[int64](result))
  else: overflow = wrapsUnsigned(k, a, b, result)

func ctz64(x: uint64): int32 {.intrinsic: "Ctz", noSideEffect.}
func clz64(x: uint64): int32 {.intrinsic: "Clz", noSideEffect.}
func bswap64(x: uint64): uint64 {.intrinsic: "Bswap", noSideEffect.}

proc popCount*(x: uint64): int =
  ## Adds the bits of each pair, then of each 4 bits and of each byte. The product has the sum of all bytes on top.
  var n = x - ((x shr 1'u64) and 0x5555555555555555'u64)
  n = (n and 0x3333333333333333'u64) + ((n shr 2'u64) and 0x3333333333333333'u64)
  n = (n + (n shr 4'u64)) and 0x0f0f0f0f0f0f0f0f'u64
  result = int((n * 0x0101010101010101'u64) shr 56'u64)

proc trailingZeros*(x: uint64; bits: int): int =
  ## `bits` for 0.
  if x == 0'u64: bits else: min(int(ctz64(x)), bits)

proc leadingZeros*(x: uint64; bits: int): int =
  ## `bits` for 0.
  if x == 0'u64: bits else: bits - 64 + int(clz64(x))

proc swapBytes*(x: uint64; size: int): uint64 =
  ## `size` is from 1 to 8.
  bswap64(x) shr uint64(64 - 8 * size)
