# expect: use-after-free 21
# system: linux
# epoll gives back a pointer whose object is gone.
import std/syncio
type
  Event {.packed.} = object
    events: uint32
    data: nil pointer
  Task = object
    id: int
proc eventFd(first: cuint; flags: cint): cint {.importc: "eventfd", header: "<sys/eventfd.h>".}
proc epollCreate(flags: cint): cint {.importc: "epoll_create1", header: "<sys/epoll.h>".}
proc epollCtl(ep, op, fd: cint; event: ptr Event): cint {.importc: "epoll_ctl", nodecl.}
proc epollWait(ep: cint; events: ptr Event; most, timeout: cint): cint {.importc: "epoll_wait", nodecl.}
let task = cast[ptr Task](alloc(sizeof(Task)))
task.id = 7
let ep = epollCreate(0)
var event = Event(events: 1'u32, data: task)
if epollCtl(ep, 1, eventFd(1, 0), addr event) == 0: dealloc task
if epollWait(ep, addr event, 1, -1) == 1 and event.data != nil:
  echo cast[ptr Task](event.data).id
