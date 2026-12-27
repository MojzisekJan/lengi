## Integers of 128 bits in C files. `cnodes.nim` makes a call of `lengi_wide` from each operation:
##
##   int lengi_wide(int op, long a, long a1, long b, long b1, int is_signed, long *low, long *high)
##
## `a1` and `b1` are the upper halves. A comparison returns its result, every other operation stores two halves.

type
  Wide* = object
    low*, high*: uint64

const
  Equal* = 10
  Less* = 11
  Sign = 1'u64 shl 63

proc isNegative(x: Wide): bool {.inline.} = (x.high and Sign) != 0'u64

proc negated(x: Wide): Wide =
  result = Wide(low: not x.low + 1'u64, high: not x.high)
  if x.low == 0'u64: result.high = result.high + 1'u64

proc isBelow(a, b: Wide): bool {.inline.} = a.high < b.high or a.high == b.high and a.low < b.low

proc less(a, b: Wide): Wide {.inline.} =
  Wide(low: a.low - b.low, high: a.high - b.high - (if a.low < b.low: 1'u64 else: 0'u64))

proc product(a, b: Wide): Wide =
  const Half = 0xFFFFFFFF'u64
  let x = a.low shr 32
  let y = a.low and Half
  let v = b.low shr 32
  let w = b.low and Half
  let middle = x * w + ((y * w) shr 32)
  let other = y * v + (middle and Half)
  result = Wide(low: a.low * b.low,
                high: x * v + (middle shr 32) + (other shr 32) + a.high * b.low + a.low * b.high)

proc divided(a, b: Wide; rest: var Wide): Wide =
  ## Without signs.
  if (a.high or b.high) == 0'u64:
    rest = Wide(low: a.low mod b.low, high: 0'u64)
    return Wide(low: a.low div b.low, high: 0'u64)
  result = Wide(low: 0'u64, high: 0'u64)
  rest = Wide(low: 0'u64, high: 0'u64)
  for i in 0 .. 127:
    let k = 127 - i
    let top = isNegative(rest)
    let bit = if k > 63: (a.high shr uint64(k - 64)) and 1'u64 else: (a.low shr uint64(k)) and 1'u64
    rest = Wide(low: (rest.low shl 1) or bit, high: (rest.high shl 1) or (rest.low shr 63))
    if top or not isBelow(rest, b):
      rest = less(rest, b)
      if k > 63: result.high = result.high or (1'u64 shl uint64(k - 64))
      else: result.low = result.low or (1'u64 shl uint64(k))

proc compute*(op: int; a, b: Wide; isSigned: bool): Wide =
  ## `op` has to be below `Equal`, and `b` not 0 in a division. A shift by more than 127 bits is computed as by 64.
  let by = b.low
  case op
  of 0:
    let low = a.low + b.low
    result = Wide(low: low, high: a.high + b.high + (if low < a.low: 1'u64 else: 0'u64))
  of 1: result = less(a, b)
  of 2: result = product(a, b)
  of 3, 4:
    let below = isSigned and isNegative(a)
    let otherBelow = isSigned and isNegative(b)
    var rest = Wide(low: 0'u64, high: 0'u64)
    result = divided((if below: negated(a) else: a), (if otherBelow: negated(b) else: b), rest)
    if op == 4: result = rest
    if (if op == 3: below != otherBelow else: below): result = negated(result)
  of 5:
    if b.high != 0'u64 or by > 127'u64 or by == 64'u64: result = Wide(low: 0'u64, high: a.low)
    elif by > 64'u64: result = Wide(low: 0'u64, high: a.low shl (by - 64'u64))
    elif by == 0'u64: result = a
    else: result = Wide(low: a.low shl by, high: (a.high shl by) or (a.low shr (64'u64 - by)))
  of 6:
    let fill = if isSigned and isNegative(a): not 0'u64 else: 0'u64
    if b.high != 0'u64 or by > 127'u64 or by == 64'u64: result = Wide(low: a.high, high: fill)
    elif by > 64'u64: result = Wide(low: (a.high shr (by - 64'u64)) or (fill shl (128'u64 - by)), high: fill)
    elif by == 0'u64: result = a
    else: result = Wide(low: (a.low shr by) or (a.high shl (64'u64 - by)), high: (a.high shr by) or (fill shl (64'u64 - by)))
  of 7: result = Wide(low: a.low and b.low, high: a.high and b.high)
  of 8: result = Wide(low: a.low or b.low, high: a.high or b.high)
  else: result = Wide(low: a.low xor b.low, high: a.high xor b.high)

proc isLess*(a, b: Wide; isSigned: bool): bool =
  if isSigned: isBelow(Wide(low: a.low, high: a.high xor Sign), Wide(low: b.low, high: b.high xor Sign))
  else: isBelow(a, b)
