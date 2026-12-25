# expect: deadlock 18
# system: macosx
# Both ends of the pipe belong to the program, and nobody writes.
type Event = object
  ident: uint
  filter: int16
  flags: uint16
  fflags: uint32
  data: int
  udata: nil pointer
proc kqueue(): cint {.importc: "kqueue".}
proc kevent(kq: cint; changes: nil ptr Event; n: cint; events: nil ptr Event; most: cint; limit: nil pointer): cint {.
  importc: "kevent".}
proc pipe(fds: ptr cint): cint {.importc: "pipe".}
var fds: array[2, cint]
discard pipe(addr fds[0])
var event = Event(ident: uint(fds[0]), filter: -1, flags: 1, fflags: 0, data: 0, udata: nil)
discard kevent(kqueue(), addr event, 1, addr event, 1, nil)
