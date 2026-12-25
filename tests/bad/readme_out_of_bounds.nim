# expect: out-of-bounds 4
import std/syncio
let p = cast[ptr UncheckedArray[int]](alloc0(4 * sizeof(int)))
echo p[4]
dealloc p
