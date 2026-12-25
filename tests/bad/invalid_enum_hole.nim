# expect: invalid-value 7
# 3 is between the values but is not one of them.
import std/syncio
type Signal = enum negative = -300, hangup = 1, kill = 9
var number = 3'i32
let signal = cast[ptr Signal](addr number)
if signal[] == kill: echo "kill"
