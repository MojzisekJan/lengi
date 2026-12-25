# system: linux
# Timers, eventfd and poll. The hours pass at once in lengi, so the test compares only what does not depend on the clock.
import std/syncio
type
  File = object
    fd: cint
    events, found: int16
  Span = object
    sec, nsec, firstSec, firstNsec: int
proc timerCreate(clock, flags: cint): cint {.importc: "timerfd_create", header: "<sys/timerfd.h>".}
proc timerSet(fd, flags: cint; wanted, old: nil ptr Span): cint {.importc: "timerfd_settime", header: "<sys/timerfd.h>".}
proc timerGet(fd: cint; now: ptr Span): cint {.importc: "timerfd_gettime", header: "<sys/timerfd.h>".}
proc eventFd(first: cuint; flags: cint): cint {.importc: "eventfd", header: "<sys/eventfd.h>".}
proc poll(files: ptr File; n: culong; timeout: cint): cint {.importc: "poll", header: "<poll.h>".}
proc readFd(fd: cint; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc writeFd(fd: cint; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc closeFd(fd: cint): cint {.importc: "close", header: "<unistd.h>".}

let timer = timerCreate(1, 0x800)
let event = eventFd(3, 0x800)
var files = [File(fd: timer, events: 1, found: 0), File(fd: event, events: 1, found: 0)]
var count = 0'u64
echo poll(addr files[0], 2, 0), files[0].found, files[1].found
echo readFd(event, addr count, 8), count, " ", readFd(event, addr count, 8)
echo poll(addr files[0], 2, 5)
var span = Span(sec: 0, nsec: 0, firstSec: 0, firstNsec: 20_000_000)
var old = span
echo timerSet(timer, 0, addr span, addr old), old.firstNsec
echo timerGet(timer, addr old), old.firstNsec > 0 and old.firstNsec <= 20_000_000
echo poll(addr files[0], 2, -1), files[0].found, files[1].found
echo readFd(timer, addr count, 8), count, " ", readFd(timer, addr count, 8)
span.firstNsec = 1_000_000_000
echo timerSet(timer, 0, addr span, nil), timerSet(event, 0, addr old, nil)
count = 5
echo writeFd(event, addr count, 8), poll(addr files[0], 2, -1), files[0].found, files[1].found
echo closeFd(timer), closeFd(event), closeFd(event)
