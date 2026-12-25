# expect: use-after-free 24
# system: macosx
# kevent gives back a pointer whose object is gone.
import std/syncio
type
  Event = object
    ident: uint
    filter: int16
    flags: uint16
    fflags: uint32
    data: int
    udata: nil pointer
  Task = object
    id: int
proc kqueue(): cint {.importc: "kqueue".}
proc kevent(kq: cint; changes: nil ptr Event; n: cint; events: nil ptr Event; most: cint; limit: nil pointer): cint {.
  importc: "kevent".}
let task = cast[ptr Task](alloc(sizeof(Task)))
task.id = 7
var event = Event(ident: 1, filter: -10, flags: 1, fflags: 0x100_0000, data: 0, udata: task)
let queue = kqueue()
if kevent(queue, addr event, 1, nil, 0, nil) == 0: dealloc task
if kevent(queue, nil, 0, addr event, 1, nil) == 1 and event.udata != nil:
  echo cast[ptr Task](event.udata).id
