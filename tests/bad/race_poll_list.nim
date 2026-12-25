# expect: data-race 16
# poll reads the list of descriptors while another thread writes to it.
{.feature: "assumeSync".}
import std / rawthreads

type PollEntry = object
  fd: int32
  events, found: int16
proc poll(list: ptr PollEntry; n: culong; timeout: cint): cint {.importc: "poll", header: "<poll.h>".}

var
  entry = PollEntry(fd: 0'i32, events: 0'i16, found: 0'i16)
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  discard poll(addr entry, 1, 0)

proc main {.raises.} =
  create worker, work, nil
  entry.fd = 1'i32
  join worker

try: main()
except: discard
