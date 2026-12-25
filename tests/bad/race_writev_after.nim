# expect: data-race 21
# The other thread has ended before writev reads the list of buffers, but nothing orders the two.
{.feature: "assumeSync".}
import std / rawthreads

type Part = object
  place: pointer
  size: csize_t
proc writev(fd: cint; list: ptr Part; n: cint): int {.importc: "writev", header: "<sys/uio.h>".}
proc usleep(us: uint32): cint {.importc: "usleep", header: "<unistd.h>".}

var
  text = [byte('a'), byte('b')]
  part = Part(place: addr text, size: 2.csize_t)
  worker: RawThread

proc work(arg: pointer) {.nimcall.} = part.size = 1.csize_t
proc main {.raises.} =
  create worker, work, nil
  discard usleep(1000)
  discard writev(1, addr part, 1)
  join worker

try: main()
except: discard
