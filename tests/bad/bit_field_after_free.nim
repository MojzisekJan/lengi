# expect: use-after-free 11
import std/syncio

type Flags = object
  a {.bits: 3.}: uint32
  b {.bits: 5.}: uint32

let p = cast[ptr Flags](alloc0(sizeof(Flags)))
p.b = 7'u32
dealloc p
echo p.b
