import std/syncio
proc check(x, y: int32) {.noinline.} =
  echo int64(x div y), " ", (x div y) < 0'i32
  echo int64(x div -1'i32), " ", (x div -1'i32) < 0'i32
check(low(int32), -1'i32)
