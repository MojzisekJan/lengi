## Values that are only partly initialised, and bit fields.
##
## A short string is one word: the length byte and seven characters. The library writes the length first, loads the word
## and masks it, or moves the whole word. So a register whose value is not fully initialised remembers which of its
## bytes are: `prov` is then minus a number with one bit for each byte and above them the `Site` where the others began.

import values, memory, code

proc originOf*(s: Scalar): Site =
  ## Of the bytes without a value, `NoSite` if it is not known.
  if s.init or int32(s.prov) >= 0'i32: NoSite else: Site(-int32(s.prov) shr 8'i32)

proc commonOrigin(x, y: Scalar): Site =
  ## Of the bytes without a value in both. `NoSite` if there are two, or if one of them is not known.
  if x.init: originOf(y)
  elif y.init or originOf(x) == originOf(y): originOf(x)
  else: NoSite

proc knownBytes(s: Scalar): uint64 {.inline.} =
  if s.init: 0xff'u64
  elif int32(s.prov) < 0'i32: uint64(-int32(s.prov)) and 0xff'u64
  else: 0'u64

proc withBytes(bits, known: uint64; origin: Site): Scalar =
  let k = known and 0xff'u64
  if k == 0xff'u64: Scalar(bits: bits, prov: NoAlloc, init: true)
  else:
    let site = if int32(origin) < 0x800000'i32: int32(origin) else: 0'i32
    Scalar(bits: bits, prov: AllocId(-(int32(k) or (site shl 8'i32))), init: false)

proc unsetValue*(msg: string; v: Scalar): Failure =
  ## `v` is the value that was used.
  failure(UninitUse, msg, NoAlloc, int32(originOf(v)))

proc unsetFrom*(origin: Site): Scalar = withBytes(0'u64, 0'u64, origin)

proc bitMask(known: uint64): uint64 =
  ## Eight bits for each byte.
  result = 0'u64
  for i in 0'u64 .. 7'u64:
    if ((known shr i) and 1'u64) != 0'u64: result = result or (0xff'u64 shl (8'u64 * i))

proc byteMask(bits: uint64): uint64 =
  result = 0'u64
  for i in 0'u64 .. 7'u64:
    if ((bits shr (8'u64 * i)) and 0xff'u64) == 0xff'u64: result = result or (1'u64 shl i)

proc partlyExtended*(op: Op; bits: uint64; v: Scalar): Scalar =
  var size = 0'u64
  case op
  of OpSext8, OpZext8: size = 1'u64
  of OpSext16, OpZext16: size = 2'u64
  of OpSext32, OpZext32: size = 4'u64
  else: return withBytes(bits, 0'u64, originOf(v))
  let low = (1'u64 shl size) - 1'u64
  var known = knownBytes(v) and low
  let signKnown = ((known shr (size - 1'u64)) and 1'u64) != 0'u64
  if signKnown or op in {OpZext8, OpZext16, OpZext32}: known = known or not low
  result = withBytes(bits, known, originOf(v))

proc partlyCombined*(op: Op; width: uint8; x, y: Scalar; dest: var Scalar): bool =
  ## Bit operations on partly initialised values. False if the result cannot be known in parts.
  let kx = bitMask(knownBytes(x))
  let ky = bitMask(knownBytes(y))
  if kx == 0'u64 or ky == 0'u64: return false
  let origin = commonOrigin(x, y)
  case op
  of OpAnd, OpAndI:
    let known = (kx and ky) or (kx and not x.bits) or (ky and not y.bits)
    dest = withBytes(x.bits and y.bits, byteMask(known), origin)
  of OpOr, OpOrI:
    let known = (kx and ky) or (kx and x.bits) or (ky and y.bits)
    dest = withBytes(x.bits or y.bits, byteMask(known), origin)
  of OpXor, OpXorI: dest = withBytes(x.bits xor y.bits, byteMask(kx and ky), origin)
  else:
    let n = y.bits
    if not y.init or n >= uint64(width) * 8'u64: return false
    if op in {OpShl, OpShlI}: dest = withBytes(x.bits shl n, byteMask((kx shl n) or ((1'u64 shl n) - 1'u64)), origin)
    elif op in {OpShrU, OpShrUI}: dest = withBytes(x.bits shr n, byteMask((kx shr n) or not (high(uint64) shr n)),
                                                          origin)
    else:
      dest = withBytes(cast[uint64](cast[int64](x.bits) shr cast[int64](n)),
                       byteMask(cast[uint64](cast[int64](kx) shr cast[int64](n))), origin)
  result = true

proc isDecided*(op: Op; x, y: Scalar): bool {.noinline.} =
  ## Whether `==` or `!=` has the same result for all values of the bytes that are not initialised: two known bytes
  ## differ. `isOom` in the standard library compares the first word of a string in this way.
  let known = bitMask(knownBytes(x) and knownBytes(y))
  result = op in {OpSetEq, OpSetNe, OpJEq, OpJNe, OpJEqI, OpJNeI} and ((x.bits xor y.bits) and known) != 0'u64

proc partlyLoaded*(m: Machine; address: Pointer; size: int; dest: var Scalar) {.noinline.} =
  ## After a load of something that is not fully initialised.
  let p = settled(m.mem, address)
  var known = 0xff'u64 and not ((1'u64 shl uint64(size)) - 1'u64)
  for i in 0 ..< size:
    var b = unset()
    if (tryLoad(m.mem, p + i, 1, 1, b) or not loadScalar(m.mem, p + i, 1, 1, b).failed) and b.init:
      known = known or (1'u64 shl uint64(i))
  dest = withBytes(dest.bits, known, originAt(m.mem, p, size))

proc partlyStored*(m: Machine; address: Pointer; size, align: int; v: Scalar): Failure {.noinline.} =
  ## The store of something that is not fully initialised.
  result = storeParts(m.mem, address, size, align, v, knownBytes(v))
  if not result.failed: nameOrigin m.mem, address, size, originOf(v)

proc bitAlign(place: int32): int {.inline.} = int((place shr 8'i32) and 0xff'i32)

proc alignedPlace(p: Pointer; place: int32): Pointer {.inline.} =
  ## Where the unit of a bit field would begin that has the alignment of its type. See `bitOperand`.
  p + -int(place shr 16'i32)

proc isMisaligned(p: Pointer; place: int32): bool {.inline.} =
  (alignedPlace(p, place).address and uint64(bitAlign(place) - 1)) != 0'u64

proc loadBits*(m: Machine; p: Pointer; first, width: int; place: int32; dest: var Scalar): Failure {.noinline.} =
  ## A bit field, byte by byte, because in a packed object it can lie across the units of its type.
  if isMisaligned(p, place):     # always an error
    return loadScalar(m.mem, alignedPlace(p, place), bitAlign(place), bitAlign(place), dest)
  dest = number(0)
  result = ok()
  for i in first shr 3 .. (first + width - 1) shr 3:
    var b = unset()
    result = loadScalar(m.mem, p + i, 1, 1, b)
    if result.failed: return
    if not b.init: dest.init = false
    let at = 8 * i - first
    dest.bits = dest.bits or (if at >= 0: b.bits shl uint64(at) else: b.bits shr uint64(-at))
  let up = uint64(64 - width)
  let signed = (place and 1'i32) != 0'i32
  dest.bits = if signed: cast[uint64](cast[int64](dest.bits shl up) shr cast[int64](up)) else: (dest.bits shl up) shr up
  if not dest.init:
    let start = first shr 3
    dest = withBytes(dest.bits, 0'u64, originAt(m.mem, p + start, (first + width - 1) shr 3 - start + 1))

proc storeBits*(m: Machine; p: Pointer; first, width: int; place: int32; v: Scalar): Failure {.noinline.} =
  ## The other bits of the bytes stay. A byte has one flag for all of its bits. It is set if `v` has a value, or if the
  ## byte had one and keeps some of its bits. The other bits of a byte that was uninitialised become 0.
  if isMisaligned(p, place):     # always an error
    return storeScalar(m.mem, alignedPlace(p, place), bitAlign(place), bitAlign(place), number(0))
  result = ok()
  for i in first shr 3 .. (first + width - 1) shr 3:
    let q = p + i
    let lo = max(first - 8 * i, 0)
    let hi = min(first + width - 8 * i, 8)
    let mask = ((1'u64 shl uint64(hi - lo)) - 1'u64) shl uint64(lo)
    let at = 8 * i - first
    let part = if at >= 0: v.bits shr uint64(at) else: v.bits shl uint64(-at)
    var b = unset()
    result = loadScalar(m.mem, q, 1, 1, b)
    if result.failed: return
    if not b.init: b.bits = 0'u64
    let hasValue = v.init or b.init and mask != 0xff'u64
    b = Scalar(bits: (b.bits and not mask) or (part and mask), prov: NoAlloc, init: hasValue)
    result = storeScalar(m.mem, q, 1, 1, b)
    if result.failed: return
    if not hasValue: nameOrigin m.mem, q, 1, originOf(v)

proc bitBytes*(p: Pointer; i: Instr): Pointer = p + int(i.k shr 3'u8)
proc bitByteCount*(i: Instr): int = (int(i.k and 7'u8) + int(i.x) + 7) shr 3
