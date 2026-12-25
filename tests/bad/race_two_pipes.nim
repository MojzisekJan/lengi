# expect: data-race 30
# system: linux
# A read from one pipe does not wait for a write to another one.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

proc pipe(fds: ptr cint): cint {.importc: "pipe".}
proc readFd(fd: cint; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc writeFd(fd: cint; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc usleep(us: cuint): cint {.importc: "usleep".}

var
  a, b: array[2, cint]
  shared = 0
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  var c = 'x'
  shared = 1
  discard writeFd(a[1], addr c, 1)

proc main {.raises.} =
  discard pipe(addr a[0])
  discard pipe(addr b[0])
  var c = 'y'
  discard writeFd(b[1], addr c, 1)
  create worker, work, nil
  discard usleep(1000)
  discard readFd(b[0], addr c, 1)
  shared = 2
  join worker
  echo shared

try: main()
except: echo "no thread"
