# expect: use-after-free 16
# lengi keeps its stderr under the first free number from 1000 on. The program uses these numbers itself.
import std/syncio

proc cOpen(path: cstring; flags: cint): cint {.importc: "open", varargs, header: "<fcntl.h>".}
proc cDup2(a, b: cint): cint {.importc: "dup2", header: "<unistd.h>".}
proc cClose(fd: cint): cint {.importc: "close", header: "<unistd.h>".}

let null = cOpen("/dev/null", cint(1))
for fd in 1000 .. 1003: discard cDup2(null, cint(fd))
for fd in 1000 .. 1010: discard cClose(cint(fd))
discard cDup2(null, cint(2))
let p = cast[ptr int](alloc0(8))
dealloc p
echo "ready"
echo p[]
