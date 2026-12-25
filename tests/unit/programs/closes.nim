## Closes all descriptors that it did not open, as a daemon does, and writes a file before an error.
import std/syncio
proc open(path: cstring; flags: cint): cint {.importc, header: "<fcntl.h>", varargs.}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
proc write(fd: cint; p: cstring; n: csize_t): int {.importc, header: "<unistd.h>".}

for fd in 3 .. 1100: discard close(cint(fd))
for i in 0 ..< 4:
  let fd = open("nimcache/closes.out", cint(0o102 or 0o1000), cint(0o644))   # O_RDWR or O_CREAT or O_TRUNC
  if write(fd, "hello", 5) != 5: quit 1
let p = cast[ptr int](8)
p[] = 1
