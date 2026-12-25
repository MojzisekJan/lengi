# system: macosx
# Threads that wait for a pipe and for an event of the program through kevent.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

type
  Event = object
    ident: uint
    filter: int16
    flags: uint16
    fflags: uint32
    data: int
    udata: nil pointer
  Span = object
    sec, nsec: int
  Name = object
    text: string
proc kqueue(): cint {.importc: "kqueue".}
proc kevent(kq: cint; changes: nil ptr Event; n: cint; events: nil ptr Event; most: cint; limit: nil ptr Span): cint {.
  importc: "kevent".}
proc pipe(fds: ptr cint): cint {.importc: "pipe".}
proc readFd(fd: cint; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc writeFd(fd: cint; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc closeFd(fd: cint): cint {.importc: "close", header: "<unistd.h>".}
proc errnoPlace(): ptr cint {.importc: "__error", header: "<errno.h>".}

const
  Read = -1'i16
  Write = -2'i16
  User = -10'i16
  Add = 1'u16
  Delete = 2'u16
  OneShot = 0x10'u16
  Clear = 0x20'u16
  Trigger = 0x100_0000'u32

var
  pipes: array[2, cint]
  shared = 0
  worker: RawThread
let queue = kqueue()

proc change(ident: int; filter: int16; flags: uint16; name: nil ptr Name = nil; fflags = 0'u32): cint =
  var e = Event(ident: uint(ident), filter: filter, flags: flags, fflags: fflags, data: 0, udata: name)
  result = kevent(queue, addr e, 1, nil, 0, nil)

proc show(limit: nil ptr Span) =
  var events = default(array[4, Event])
  let n = kevent(queue, nil, 0, addr events[0], 4, limit)
  echo "events: ", n
  for i in 0 ..< int(n):
    let e = events[i]
    let p = e.udata
    echo e.filter, " ", e.flags, " ", e.data, " ", (if p == nil: "nothing" else: cast[ptr Name](p)[].text)

proc work(arg: pointer) {.nimcall.} =
  var byte = 'x'
  shared = 5
  discard writeFd(pipes[1], addr byte, 1)

proc trigger(arg: pointer) {.nimcall.} =
  shared = 7
  discard change(1, User, 0'u16, nil, Trigger)

proc main {.raises.} =
  var name = Name(text: "the pipe")
  var own = Name(text: "the program")
  var now = Span(sec: 0, nsec: 0)
  var soon = Span(sec: 0, nsec: 20_000_000)
  var wrong = Span(sec: 0, nsec: -1)
  echo pipe(addr pipes[0])
  echo change(int(pipes[0]), Read, Add or OneShot, addr name)
  show addr now
  show addr soon
  create worker, work, nil
  show nil
  join worker
  echo shared
  show addr now
  echo change(1, User, Add or Clear, addr own)
  create worker, trigger, nil
  show nil
  join worker
  echo shared
  echo change(int(pipes[1]), Write, Add), change(int(pipes[1]), Write, Delete)
  show addr now
  # calls that fail
  echo change(int(pipes[1]), Write, Delete), " ", errnoPlace()[]
  echo change(999, Read, Add), " ", errnoPlace()[]
  show addr wrong
  echo errnoPlace()[]
  echo closeFd(queue), change(1, User, Delete), " ", errnoPlace()[]

try: main()
except: echo "no thread"
