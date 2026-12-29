# expect: invalid-value 10
# 0 to 3 and 7 to 9 are values, 5 is not.
import std/syncio
type Level = enum empty, few, half, most, full = 7, over, burst
var numbers = [0'u8, 1'u8, 2'u8, 3'u8, 7'u8, 8'u8, 9'u8, 5'u8]
let levels = cast[ptr array[8, Level]](addr numbers)
var sum = 0
for i in 0 ..< 8:
  # each value of the type is accepted
  sum = sum + ord(levels[][i])
  echo sum
