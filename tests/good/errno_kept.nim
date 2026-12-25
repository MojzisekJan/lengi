# A call that succeeds does not touch errno.
import std/syncio
proc write(fd: cint; p: pointer; n: csize_t): int {.importc, header: "<unistd.h>".}
proc close(fd: cint): cint {.importc, header: "<unistd.h>".}
when defined(macosx):
  proc errnoPlace(): ptr cint {.importc: "__error", header: "<errno.h>".}
else:
  proc errnoPlace(): ptr cint {.importc: "__errno_location", header: "<errno.h>".}
var c = '\n'
echo close(-1), " ", errnoPlace()[]
errnoPlace()[] = 0
discard write(1, addr c, csize_t(1))
echo errnoPlace()[]
errnoPlace()[] = 77
discard write(1, addr c, csize_t(1))
echo errnoPlace()[]
