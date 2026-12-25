# expect: data-race 29
# sendmsg reads the second part of the message while another thread may still write there.
{.feature: "assumeSync".}
import std / rawthreads

type
  Part = object
    place: pointer
    size: csize_t
  Message = object
    address: nil pointer
    addressSize: cuint
    parts: ptr Part
    count: csize_t
    extra: nil pointer
    extraSize: csize_t
    flags: cint
proc socketpair(domain, kind, protocol: cint; fds: ptr cint): cint {.importc, header: "<sys/socket.h>".}
proc sendmsg(fd: cint; m: ptr Message; flags: cint): int {.importc: "sendmsg".}
proc usleep(n: cuint): cint {.importc, header: "<unistd.h>".}

var first, second = 1
var parts = [Part(place: addr first, size: 8), Part(place: addr second, size: 8)]
var fds = [cint(0), cint(0)]

proc work(arg: pointer) {.nimcall.} =
  var message = Message(address: nil, addressSize: 0, parts: addr parts[0], count: 2, extra: nil, extraSize: 0, flags: 0)
  discard usleep(1000)
  discard sendmsg(fds[1], addr message, 0)

proc main {.raises.} =
  discard socketpair(1, 1, 0, addr fds[0])
  var a: RawThread
  create a, work, nil
  second = 2
  join a

try: main()
except: discard
