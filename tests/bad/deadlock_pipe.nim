# expect: deadlock 8
# Only the program itself could write to the pipe.
import std/syncio
proc pipe(fds: ptr cint): cint {.importc: "pipe", header: "<unistd.h>".}
proc readFd(fd: cint; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
var fds: array[2, cint]
var x = 0
if pipe(addr fds[0]) == 0: echo readFd(fds[0], addr x, sizeof(x))
