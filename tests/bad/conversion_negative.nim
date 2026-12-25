# expect: bad-conversion 9
# -0.5 becomes 0, but -1.0 does not fit into an unsigned type.
import std/syncio

var list = @[-0.5, -1.0]
var small: uint8 = 1

for x in list:
  small = uint8(x)
  echo small
