# expect: invalid-pointer 4
import std/syncio
let p = cast[ptr int](0x4000)
echo p[]
