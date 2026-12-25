# expect: data-race 17
# writev reads the list of buffers while another thread writes to it.
{.feature: "assumeSync".}
import std / rawthreads

type Part = object
  place: pointer
  size: csize_t
proc writev(fd: cint; list: ptr Part; n: cint): int {.importc: "writev", header: "<sys/uio.h>".}

var
  text = [byte('a'), byte('b')]
  part = Part(place: addr text, size: 2.csize_t)
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  discard writev(1, addr part, 1)

proc main {.raises.} =
  create worker, work, nil
  part.size = 1.csize_t
  join worker

try: main()
except: discard
