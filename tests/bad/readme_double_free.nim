# expect: double-free 5
import std/syncio
let p = alloc0(16)
dealloc p
dealloc p
