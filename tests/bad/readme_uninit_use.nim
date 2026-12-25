# expect: uninit-use 4
import std/syncio
let p = cast[ptr int](alloc(sizeof(int)))
if p[] > 0: echo "positive"
dealloc p
