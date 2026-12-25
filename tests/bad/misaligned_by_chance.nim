# expect: misaligned 8
# lengi: --many-seeds:2
# With the first seed the address is even by chance.
import std/syncio
var bytes: array[16, uint8]
let p = cast[ptr UncheckedArray[uint8]](addr bytes)
let number = cast[ptr uint16](addr p[1])
echo number[]
