## A program that closes all files but the standard ones, and then has an error if an argument is given.
import std / [syncio, cmdline]
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
for fd in 3 .. 1100: discard close(cint(fd))
let p = cast[ptr int](alloc0(8))
if paramCount() > 0: dealloc p
echo p[]
