import std / syncio

proc half(x: int): int {.requires: x > 0.} =
  result = x div 2

proc never(x: int): int {.requires: x > 0.} =
  result = x

echo half(4)
if half(2) > 1:
  echo never(1)
