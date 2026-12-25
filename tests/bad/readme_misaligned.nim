# expect: misaligned 5
import std/syncio
var bytes: array[16, uint8]
let p = cast[ptr uint32](addr bytes[1])
echo p[]
