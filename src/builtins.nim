## The intrinsics of Nimony as plain operations. Threads take turns between instructions, so an atomic operation needs
## nothing special here. What it means for the order of the threads is noted in `eval.nim`.

import "../compiler/src/lib" / intrinsics
import values, memory, code, cmath, arithmetic, partial

proc bitOperation(op: IntrinsicOp; v: uint64; width: int): Scalar =
  let x = canonical(v, -width)
  case op
  of CtzOp: number(trailingZeros(x, width * 8))
  of ClzOp: number(leadingZeros(x, max(width * 8, 32)))
  of PopcountOp: number(popCount(x))
  else: Scalar(bits: swapBytes(x, width), prov: NoAlloc, init: true)

proc floatIntrinsic(op: IntrinsicOp; v: Scalar; width: int): Scalar =
  let x = if width == 4: float64(asF32(v)) else: asF64(v)
  var r = 0.0
  case op
  of SqrtOp: r = cSqrt(x)
  of FloorOp: r = cFloor(x)
  of CeilOp: r = cCeil(x)
  of TruncOp: r = cTrunc(x)
  else: r = cRound(x)
  result = if width == 4: ofF32(float32(r)) else: ofF64(r)

proc combine(op: IntrinsicOp; a, b: Scalar): Scalar =
  result = Scalar(bits: b.bits, prov: merged(a.prov, b.prov), init: a.init and b.init)
  case op
  of AtomicFetchAddOp, AtomicAddFetchOp: result.bits = a.bits + b.bits
  of AtomicFetchSubOp, AtomicSubFetchOp:
    result.bits = a.bits - b.bits
    result.prov = difference(a.prov, b.prov, a.bits, b.bits)
  of AtomicFetchAndOp: result.bits = a.bits and b.bits
  of AtomicFetchOrOp: result.bits = a.bits or b.bits
  of AtomicFetchXorOp: result.bits = a.bits xor b.bits
  else: result = b

proc unsetAtomic(m: Machine; p: Pointer; width: int): Failure =
  failure(UninitUse, "an atomic operation uses an uninitialised value", NoAlloc, int32(originAt(m.mem, p, width)))

proc compareExchange(m: Machine; a: Regs; width: int; dest: var Scalar): Failure =
  ## The arguments are the place, the address of the expected value and the new value. When the place holds something
  ## else, the expected value becomes what is there.
  var now = unset()
  var expected = unset()
  result = loadNoted(m.mem, toPointer(a[0]), width, width, now)
  if not result.failed: result = loadScalar(m.mem, toPointer(a[1]), width, width, expected)
  if result.failed: return
  if not now.init: return unsetAtomic(m, toPointer(a[0]), width)
  if not expected.init: return unsetAtomic(m, toPointer(a[1]), width)
  let same = canonical(now.bits, -width) == canonical(expected.bits, -width)
  dest = number(ord(same))
  if same: result = storeScalar(m.mem, toPointer(a[0]), width, width, a[2])
  else: result = storeScalar(m.mem, toPointer(a[1]), width, width, now)

proc storeAny(m: Machine; p: Pointer; width: int; v: Scalar): Failure =
  if v.init: storeScalar(m.mem, p, width, width, v) else: partlyStored(m, p, width, width, v)

proc update(m: Machine; op: IntrinsicOp; a: Regs; width: int; dest: var Scalar): Failure =
  ## Reads, computes and writes. `dest` is the old value or the new one.
  var old = unset()
  result = loadNoted(m.mem, toPointer(a[0]), width, width, old)
  if result.failed: return
  if not old.init and op != AtomicExchangeOp:
    return unsetAtomic(m, toPointer(a[0]), width)
  let now = combine(op, old, a[1])
  result = storeAny(m, toPointer(a[0]), width, now)
  dest = if op in {AtomicAddFetchOp, AtomicSubFetchOp}: now else: old

proc orderError(order: Scalar; isLoad: bool): Failure =
  ## C and C++ define no store that acquires and no load that releases.
  const
    Consume = 1
    Acquire = 2
    Release = 3
    AcqRel = 4
  let x = int(order.bits and 0xff'u64)
  result = ok()
  if isLoad and x in Release .. AcqRel: result = failure(BadCall, "an atomic load with a memory order that releases")
  elif not isLoad and (x in Consume .. Acquire or x == AcqRel):
    result = failure(BadCall, "an atomic store with a memory order that acquires")

proc callIntrinsic*(m: Machine; op: IntrinsicOp; a: Regs; n, width: int; dest: var Scalar): Failure =
  for i in 0 ..< n:
    if not a[i].init and not (i == 1 and op in {AtomicStoreOp, AtomicExchangeOp}):
      return failure(UninitUse, "an intrinsic uses an uninitialised value")
  dest = number(0)
  result = ok()
  case op
  of CtzOp, ClzOp, PopcountOp, BswapOp: dest = bitOperation(op, a[0].bits, width)
  of SqrtOp, FloorOp, CeilOp, TruncOp, RoundOp: dest = floatIntrinsic(op, a[0], width)
  of AtomicThreadFenceOp, AtomicSignalFenceOp, CpuRelaxOp: discard
  of AtomicLoadOp:
    if n > 1: result = orderError(a[1], true)
    if not result.failed: result = loadNoted(m.mem, toPointer(a[0]), width, width, dest)
  of AtomicStoreOp:
    if n > 2: result = orderError(a[2], false)
    if not result.failed: result = storeAny(m, toPointer(a[0]), width, a[1])
  of AtomicClearOp:
    if n > 1: result = orderError(a[1], false)
    if not result.failed: result = storeScalar(m.mem, toPointer(a[0]), 1, 1, number(0))
  of AtomicTestAndSetOp:
    result = loadScalar(m.mem, toPointer(a[0]), 1, 1, dest)
    if not result.failed: result = storeScalar(m.mem, toPointer(a[0]), 1, 1, number(1))
  of AtomicCompareExchangeOp: result = compareExchange(m, a, width, dest)
  of AtomicExchangeOp, AtomicFetchAddOp, AtomicFetchSubOp, AtomicFetchAndOp, AtomicFetchOrOp, AtomicFetchXorOp,
     AtomicAddFetchOp, AtomicSubFetchOp: result = update(m, op, a, width, dest)
  else: result = failure(Unsupported, "instruction " & IntrinsicNames[op])
