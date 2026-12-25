# Arms of a `case` that reach beyond high(int64).
import std/syncio

proc name(x: uint64): string {.noinline.} =
  case x
  of 0'u64: "zero"
  of 1'u64: "one"
  of 2'u64: "two"
  of 3'u64: "three"
  of 5'u64..0xffff_ffff_ffff_ffff'u64: "many"
  else: "four"

proc sign(x: int8): int {.noinline.} =
  case x
  of low(int8)..int8(-2): -2
  of int8(-1): -1
  of int8(0): 0
  of int8(1): 1
  else: 2

for x in [0'u64, 1'u64, 3'u64, 4'u64, 5'u64, 1'u64 shl 40, 0xffff_ffff_ffff_ffff'u64]: echo name(x)
for x in [int8(-128), int8(-2), int8(-1), int8(0), int8(1), int8(127)]: echo sign(x)
