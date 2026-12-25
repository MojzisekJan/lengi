# expect: unsupported 15
# system: macosx
# EVFILT_TIMER follows the clock of the kernel, not the one of lengi.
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
var event = Event(ident: 1, filter: -7, flags: 1, fflags: 0, data: 10, udata: nil)
discard kevent(kqueue(), addr event, 1, addr event, 1, nil)
