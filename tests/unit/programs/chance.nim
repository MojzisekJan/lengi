## An error that depends on more than the seed.
import std/syncio
import std/crypto/sysrand

var b: array[1, byte]
discard urandom(b)
let p = cast[ptr int](alloc0(8))
if b[0] < 64'u8: dealloc p
echo p[]
