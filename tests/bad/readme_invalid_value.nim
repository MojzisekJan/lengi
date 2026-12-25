# expect: invalid-value 6
import std/syncio
type Color = enum red, green, blue
var byte = 7'u8
let color = cast[ptr Color](addr byte)
echo color[] == green
