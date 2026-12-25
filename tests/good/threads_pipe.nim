# system: linux
# Threads that wait for a pipe, a socket pair and epoll. A read must not stop the thread that writes.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

type
  Event {.packed.} = object
    events: uint32
    data: nil pointer
  Name = object
    text: string
proc pipe2(fds: ptr cint; flags: cint): cint {.importc: "pipe2", header: "<unistd.h>".}
proc socketpair(domain, kind, protocol: cint; fds: ptr cint): cint {.importc: "socketpair", header: "<sys/socket.h>".}
proc readFd(fd: cint; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc writeFd(fd: cint; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc epollCreate(flags: cint): cint {.importc: "epoll_create1", header: "<sys/epoll.h>".}
proc epollCtl(ep, op, fd: cint; event: ptr Event): cint {.importc: "epoll_ctl", nodecl.}
proc epollWait(ep: cint; events: ptr Event; most, timeout: cint): cint {.importc: "epoll_wait", nodecl.}

var
  pipes, pair: array[2, cint]
  shared = 0
  worker: RawThread

proc textOf(p: nil pointer): string =
  if p == nil: "nothing" else: cast[ptr Name](p)[].text

proc work(arg: pointer) {.nimcall.} =
  var x = 0
  for i in 1..5:
    discard readFd(pipes[0], addr x, sizeof(x))
    # the value was written before the message
    shared = shared + x
    x = shared
    discard writeFd(pair[1], addr x, sizeof(x))

proc main {.raises.} =
  echo pipe2(addr pipes[0], 0), socketpair(1, 1, 0, addr pair[0])
  var name = Name(text: "the socket")
  let ep = epollCreate(0)
  var event = Event(events: 1'u32, data: addr name)
  echo epollCtl(ep, 1, pair[0], addr event)
  var got = Event(events: 0'u32, data: nil)
  echo epollWait(ep, addr got, 1, 20)
  create worker, work, nil
  for i in 1..5:
    shared = shared + 100
    var x = i
    discard writeFd(pipes[1], addr x, sizeof(x))
    echo epollWait(ep, addr got, 1, -1), " ", textOf(got.data)
    discard readFd(pair[0], addr x, sizeof(x))
    echo x
  join worker

try: main()
except: echo "no thread"
