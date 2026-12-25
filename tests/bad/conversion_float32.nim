# expect: bad-conversion 6
# The nearest float32 to high(int32) is 2147483648.0, one too much.
import std/syncio

proc back(x: int32): int32 {.noinline.} =
  int32(float32(x))

echo back(1000)
echo back(high(int32))
