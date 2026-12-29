## The operations on single bits, compared with loops over the bits.

import std / syncio
import "../../src" / arithmetic

{.feature: "assumeSync".}

var errors = 0

proc check(what: string; x: uint64; got, expected: uint64) =
  if got != expected:
    inc errors
    stderr.write "tarithmetic: " & what & " of " & $x & ": got " & $got & ", expected " & $expected & "\n"

proc compare(x: uint64) =
  for size in [1, 2, 4, 8]:
    let bits = 8 * size
    let y = if size == 8: x else: x and ((1'u64 shl uint64(bits)) - 1'u64)
    var ones, low, high = 0
    var swapped = 0'u64
    for i in 0 ..< bits:
      if ((y shr uint64(i)) and 1'u64) == 1'u64:
        inc ones
        high = bits - 1 - i
    if y == 0'u64: high = bits
    while low < bits and ((y shr uint64(low)) and 1'u64) == 0'u64: inc low
    for i in 0 ..< size: swapped = (swapped shl 8'u64) or ((y shr uint64(8 * i)) and 0xff'u64)
    check "popCount", y, uint64(popCount(y)), uint64(ones)
    check "trailingZeros", y, uint64(trailingZeros(y, bits)), uint64(low)
    check "leadingZeros", y, uint64(leadingZeros(y, bits)), uint64(high)
    check "swapBytes", y, swapBytes(y, size), swapped

compare 0'u64
compare high(uint64)
var x = 0x9e3779b97f4a7c15'u64
for i in 0 ..< 64:
  compare 1'u64 shl uint64(i)
  compare high(uint64) shr uint64(i)
  compare x
  compare x shr uint64(i)
  x = x * 6364136223846793005'u64 + 1442695040888963407'u64
if errors > 0: quit 1
echo "tarithmetic: ok"
