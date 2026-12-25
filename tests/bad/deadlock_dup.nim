# expect: deadlock 13
# A copy of the end for writing is still open, so the read neither ends nor gets anything.
import std/syncio
proc pipe(fds: ptr cint): cint {.importc: "pipe", header: "<unistd.h>".}
proc dup(fd: cint): cint {.importc: "dup", header: "<unistd.h>".}
proc closeFd(fd: cint): cint {.importc: "close", header: "<unistd.h>".}
proc readFd(fd: cint; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
var fds = [cint(0), cint(0)]
var x = 0
discard pipe(addr fds[0])
let copy = dup(fds[1])
if copy > 0 and closeFd(fds[1]) == 0:
  echo readFd(fds[0], addr x, sizeof(x))
