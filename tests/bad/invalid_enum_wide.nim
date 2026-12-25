# expect: invalid-value 6
# An enum of 8 bytes.
import std/syncio
type Big = enum small = 0, large = 0x1_0000_0000
var number = 5'i64
if cast[ptr Big](addr number)[] == large: echo "large"
