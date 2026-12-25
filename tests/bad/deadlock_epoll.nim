# expect: deadlock 27
# system: linux
# The timer fires three times, after that nothing wakes epoll.
import std/syncio
type
  Event {.packed.} = object
    events: uint32
    data: uint64
  Span = object
    sec, nsec, firstSec, firstNsec: int
proc timerCreate(clock, flags: cint): cint {.importc: "timerfd_create", header: "<sys/timerfd.h>".}
proc timerSet(fd, flags: cint; wanted: ptr Span; old: nil pointer): cint {.importc: "timerfd_settime", nodecl.}
proc epollCreate(flags: cint): cint {.importc: "epoll_create1", header: "<sys/epoll.h>".}
proc epollCtl(ep, op, fd: cint; event: ptr Event): cint {.importc: "epoll_ctl", nodecl.}
proc epollWait(ep: cint; events: ptr Event; most, timeout: cint): cint {.importc: "epoll_wait", nodecl.}
proc readFd(fd: cint; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
let timer = timerCreate(1, 0)
let ep = epollCreate(0)
var event = Event(events: 1'u32, data: 42'u64)
discard epollCtl(ep, 1, timer, addr event)
var span = Span(sec: 3600, nsec: 0, firstSec: 7200, firstNsec: 5)
discard timerSet(timer, 0, addr span, nil)
var count = 0'u64
for i in 1..5:
  if i == 4: span.firstSec = 0; span.firstNsec = 0
  if i == 4: discard timerSet(timer, 0, addr span, nil)
  let n = epollWait(ep, addr event, 1, -1)
  echo n, " ", event.data, " ", readFd(timer, addr count, 8), " ", count
