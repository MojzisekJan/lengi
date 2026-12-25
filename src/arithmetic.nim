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

proc truncated(x: float64; size: int64): uint64 =
  ## As the SSE instructions GCC takes for it: a value that does not fit gives the smallest integer.
  const Smallest = 0x8000000000000000'u64
  let limit = 9223372036854775808.0
  if size == -8'i64 and x >= limit:
    if x < 2.0 * limit: cast[uint64](int64(x - limit)) xor Smallest else: 0'u64
  elif size == 8'i64 or size == -8'i64 or size == -4'i64:
    if x >= -limit and x < limit: cast[uint64](int64(x)) else: Smallest
  elif x > -2147483649.0 and x < 2147483648.0: cast[uint64](int64(x))
  else: cast[uint64](-2147483648'i64)

proc saturated(x: float64; size: int64): uint64 =
  ## As the instructions of ARM64: a value that does not fit gives the nearest integer, and no number gives 0.
  if x != x: return 0'u64
  let isLong = size == 8'i64 or size == -8'i64
  if size == -8'i64 or size == -4'i64:
    let limit = if isLong: 18446744073709551616.0 else: 4294967296.0
    if x <= 0.0: 0'u64
    elif x < limit: truncated(x, -8'i64)
    else: 0xffffffffffffffff'u64
  else:
    let limit = if isLong: 9223372036854775808.0 else: 2147483648.0
    if x >= limit: (if isLong: 0x7fffffffffffffff'u64 else: 0x7fffffff'u64)
    elif x < -limit: cast[uint64](if isLong: low(int64) else: -2147483648'i64)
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
  of FloatToInt:
    let x = if size == 4'i16: float64(asF32(v)) else: asF64(v)
    let i = when defined(macosx): saturated(x, to) else: truncated(x, to)
    result = Scalar(bits: canonical(i, int(to)), prov: NoAlloc, init: true)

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

proc popCount*(x: uint64): int =
  result = 0
  var left = x
  while left != 0'u64:
    left = left and (left - 1'u64)
    inc result

proc trailingZeros*(x: uint64; bits: int): int =
  ## `bits` for 0.
  result = 0
  while result < bits and ((x shr uint64(result)) and 1'u64) == 0'u64: inc result

proc leadingZeros*(x: uint64; bits: int): int =
  ## `bits` for 0.
  result = bits
  var left = x
  while left != 0'u64:
    left = left shr 1'u64
    dec result

proc swapBytes*(x: uint64; size: int): uint64 =
  result = 0'u64
  for i in 0 ..< size: result = (result shl 8'u64) or ((x shr uint64(8 * i)) and 0xff'u64)
