## Pipes, sockets, epoll and poll. The descriptors are real ones. A call that would wait does not block lengi: the
## thread waits for the descriptor, and the others go on.

import platform, values, memory, code, cnames, messages, transfer, externs, races, descriptors, threads, kqueue

const
  EventSize = 12        ## `struct epoll_event` is packed on x86-64
  Peek = 2'u64              ## `MSG_PEEK`
  AnyFile* = 0x4000_0000_0000_0000'u64   ## the clock of sockets and of calls that wait for several descriptors

proc hostFcntl(fd, command: int32; arg: int): int32 {.importc: "fcntl", header: "<fcntl.h>".}
proc hostSocket(domain, kind, protocol: int32): int32 {.importc: "socket", header: "<sys/socket.h>".}
proc hostSocketPair(domain, kind, protocol: int32; fds: ptr int32): int32 {.
  importc: "socketpair", header: "<sys/socket.h>".}
proc hostBind(fd: int32; address: nil pointer; size: uint32): int32 {.importc: "bind", header: "<sys/socket.h>".}
proc hostConnect(fd: int32; address: nil pointer; size: uint32): int32 {.importc: "connect", header: "<sys/socket.h>".}
proc hostListen(fd, backlog: int32): int32 {.importc: "listen", header: "<sys/socket.h>".}
proc hostShutdown(fd, how: int32): int32 {.importc: "shutdown", header: "<sys/socket.h>".}
proc hostSend(fd: int32; data: nil pointer; n: int; flags: int32; address: nil pointer; size: uint32): int {.
  importc: "sendto", header: "<sys/socket.h>".}
proc hostReceive(fd: int32; data: nil pointer; n: int; flags: int32; address: nil pointer; size: nil ptr uint32): int {.
  importc: "recvfrom", header: "<sys/socket.h>".}
proc hostGetOption(fd, level, name: int32; value: nil pointer; size: nil ptr uint32): int32 {.
  importc: "getsockopt", header: "<sys/socket.h>".}
proc hostSetOption(fd, level, name: int32; value: nil pointer; size: uint32): int32 {.
  importc: "setsockopt", header: "<sys/socket.h>".}
proc hostSocketName(fd: int32; address: nil pointer; size: nil ptr uint32): int32 {.
  importc: "getsockname", header: "<sys/socket.h>".}
proc hostPeerName(fd: int32; address: nil pointer; size: nil ptr uint32): int32 {.
  importc: "getpeername", header: "<sys/socket.h>".}

proc hostWrite(fd: int32; data: nil pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc hostSeek(fd: int32; offset: int; origin: int32): int {.importc: "lseek", header: "<unistd.h>".}

const TimerClocks = [0'i32, 1'i32, 7'i32, 8'i32, 9'i32]    ## that `timerfd_create` takes
const Senders* = {FnWrite, FnWritev, FnSend, FnSendTo, FnSendMsg}

proc int32At(a: Regs; i: int): int32 = int32Of(a[i])

proc loadInt(m: Machine; p: Pointer; dest: var int): Failure =
  var s = number(0)
  result = loadScalar(m.mem, p, 4, 4, s)
  if not result.failed and not s.init: result = failure(UninitUse, "a C function reads an uninitialised value", p.prov)
  dest = int(cast[int32](uint32(s.bits and 0xffffffff'u64)))

proc storeInt(m: Machine; p: Pointer; x: int): Failure = storeScalar(m.mem, p, 4, 4, number(x and 0xffffffff))

proc direction(f: CFn): int16 = (if f in Senders: Writable else: Readable)

proc flagsOf(f: CFn; a: Regs): uint64 =
  if f == FnSendMsg: a[2].bits elif f in {FnSend, FnSendTo, FnRecv, FnRecvFrom}: a[3].bits else: 0'u64

proc mayBlock(t: Threads; f: CFn; a: Regs): bool =
  ## The call may wait. A single thread may do that in the host, unless nobody else can end it.
  let fd = int32At(a, 0)
  if t.alive == 1 and not t.fromOutside and not isInner(t.files, fd): return false
  if (flagsOf(f, a) and uint64(DontWait)) != 0'u64 and not (SendsWaitAnyway and f in Senders): return false
  let status = hostFcntl(fd, 3'i32, 0)
  result = status >= 0'i32 and (int(status) and NonBlocking) == 0

proc isReady(f: CFn; a: Regs): bool =
  var files = @[waitFile(int32At(a, 0), direction(f))]
  result = poll(files, 0'i32) != 0'i32

proc mustWait*(t: Threads; f: CFn; a: Regs): bool =
  ## The call would wait now.
  mayBlock(t, f, a) and not isReady(f, a)

proc waitForFile*(t: var Threads; f: CFn; a: Regs): Action =
  waitForFiles(t, @[waitFile(int32At(a, 0), direction(f))], Never)

proc isCut*(t: Threads): bool =
  ## A signal ends the call. One that has moved some bytes is not started again.
  interrupted(t, t.list[t.current].moved > 0)

proc endWait*(t: var Threads; m: Machine; h: var Host; dest: var Scalar) =
  ## A signal came.
  let moved = t.list[t.current].moved
  finished t
  dest = number(moved)
  if moved > 0: return
  setErrno m, h, EINTR
  dest = number(-1)

type DescriptorKind = enum
  Plain, Pipe, Stream, Messages   ## Pipe: a terminal too. The last two are sockets.

proc kindOf(fd: int32): DescriptorKind =
  var kind = 0'i32
  var size = 4'u32
  if hostGetOption(fd, SocketLevel, SocketKind, cast[pointer](addr kind), addr size) == 0'i32:
    result = if kind == 1'i32: Stream else: Messages
  elif hostSeek(fd, 0, 1'i32) < 0: result = Pipe
  else: result = Plain

proc sendNow(fd: int32; data: pointer; n: int; flags: int32; address: nil pointer; size: uint32): int =
  ## Never waits, see `SendsWaitAnyway`.
  when SendsWaitAnyway:
    let status = hostFcntl(fd, 3'i32, 0)
    discard hostFcntl(fd, 4'i32, int(status) or NonBlocking)
    result = hostSend(fd, data, n, flags, address, size)
    let error = hostErrno()[]
    discard hostFcntl(fd, 4'i32, int(status))
    hostErrno()[] = error
  else: result = hostSend(fd, data, n, flags or int32(DontWait), address, size)

proc sendRest(t: var Threads; f: CFn; a: Regs; message: var Buffer; n: int; address: nil pointer; size: uint32;
              code: var int; act: var Action) =
  ## Sends what there is room for, and the thread waits with the rest. In the host the call would wait until all is sent,
  ## and the reader may be another thread of the program.
  let fd = visible(int32At(a, 0))
  let me = t.current
  let isWrite = f in {FnWrite, FnWritev}
  let kind = if mayBlock(t, f, a): kindOf(fd) else: Plain
  let sends = kind in {Stream, Messages} and n > 0 or not isWrite
  let flags = cast[int32](uint32(flagsOf(f, a) and 0xffff_ffff'u64))
  while true:
    let done = t.list[me].moved
    let rest = cast[pointer](addr message[done])
    let part = if kind == Pipe: min(n - done, PipePart) else: n - done
    clearErrno()
    let options = if done > 0: flags or NoSignal else: flags
    let got = if not sends: hostWrite(fd, rest, part)
              elif kind in {Stream, Messages}: sendNow(fd, rest, part, options, address, size)
              else: hostSend(fd, rest, part, options, address, size)
    let isFull = got < 0 and kind in {Stream, Messages} and hostErrno()[] == int32(EAGAIN)
    if got < 0 and not isFull:
      code = if done > 0: done else: got
      return
    if got > 0: t.list[me].moved = done + got
    code = t.list[me].moved
    if not isFull and (code >= n or got == 0 or kind == Plain): return
    if isFull or not isReady(f, a):
      act = waitForFile(t, f, a)
      return

proc sendsInParts*(t: Threads; f: CFn; a: Regs): bool =
  ## `write` and `writev` that must not go to the host as they are.
  result = f in {FnWrite, FnWritev} and a[0].init and a[1].init and a[2].init and
    (f == FnWrite or a[2].bits <= MaxParts) and (t.list[t.current].moved > 0 or mayBlock(t, f, a))

proc writeInParts*(t: var Threads; m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar; act: var Action): Failure =
  var message: Buffer = @[]
  var n = cast[int](a[2].bits)
  if f == FnWrite: result = fetch(m, toPointer(a[1]), n, message)
  else:
    var parts: seq[IoPart] = @[]
    result = loadParts(m, toPointer(a[1]), n, parts)
    if not result.failed: result = gather(m, parts, message)
    n = message.len - 1
  if result.failed: return
  var code = 0
  sendRest t, f, a, message, n, nil, 0'u32, code, act
  if act == Wait: return
  finished t
  if code < 0: keepErrno m, h
  elif code > 0: noteOutput int32At(a, 0), message[code - 1]
  dest = number(code)

proc timeLimit(ms: int32; now: int64): int64 =
  if ms < 0'i32: Never else: now + int64(ms) * 1_000_000'i64

proc epollControl(t: var Threads; m: Machine; a: Regs; code: var int): Failure =
  let ep = int32At(a, 0)
  let op = int32At(a, 1)
  let fd = int32At(a, 2)
  var event = buffer(EventSize)
  result = ok()
  if a[3].bits != 0'u64:
    let p = toPointer(a[3])
    var s = number(0)
    result = loadScalar(m.mem, p, 4, 1, s)
    if result.failed: return
    if not s.init: return failure(UninitUse, "epoll_ctl reads uninitialised events", p.prov)
    for i in 0 ..< EventSize:   # part of the union may be unset
      var b = number(0)
      result = loadScalar(m.mem, p + i, 1, 1, b)
      if result.failed: return
      if b.init: event[i] = uint8(b.bits)
    var user = number(0)
    if tryLoad(m.mem, p + 4, 8, 1, user): keepPointer t.files, user
  code = int(hostEpollCtl(ep, op, fd, if a[3].bits != 0'u64: data(event) else: cast[pointer](0)))
  if code == 0:
    if op == 1'i32: watch t.files, ep, fd
    elif op == 2'i32: unwatch t.files, ep, fd

proc epollWait(t: var Threads; m: Machine; a: Regs; now: int64; code: var int; act: var Action): Failure =
  let ep = int32At(a, 0)
  let wanted = int(int32At(a, 2))
  let most = min(wanted, 1_000_000)     # it may always give fewer
  result = ok()
  code = 0
  if wanted <= 0 or wanted > int(high(int32)) div EventSize:
    code = -EINVAL
    return
  var events = buffer(most * EventSize)
  code = int(hostEpollWait(ep, data(events), int32(most), 0'i32))
  if code == 0 and int32At(a, 3) != 0'i32 and not timedOut(t):
    if interrupted(t, true): code = -EINTR
    else: act = waitForFiles(t, @[waitFile(ep, Readable)], timeLimit(int32At(a, 3), now))
    return
  for i in 0 ..< code:
    let p = toPointer(a[1]) + i * EventSize
    var user = 0'u64
    for k in 0 ..< 8: user = user or (uint64(events[i * EventSize + 4 + k]) shl uint64(8 * k))
    var part = buffer(4)
    for k in 0 ..< 4: part[k] = events[i * EventSize + k]
    result = put(m, p, part, 4)
    if result.failed: return
    result = storeScalar(m.mem, p + 4, 8, 1, withPointer(t.files, user))
    if result.failed: return

proc pollCall(t: var Threads; m: Machine; a: Regs; now: int64; code: var int; act: var Action): Failure =
  let n = limit(a[1])
  var files: seq[WaitFile] = @[]
  result = ok()
  code = 0
  for i in 0 ..< n:
    let p = toPointer(a[0]) + 8 * i
    var fd = 0
    result = loadInt(m, p, fd)
    if result.failed: return
    var events = number(0)
    result = loadScalar(m.mem, p + 4, 2, 2, events)
    if result.failed: return
    if not events.init: return failure(UninitUse, "poll reads uninitialised events", p.prov)
    files.add waitFile(int32(fd), cast[int16](uint16(events.bits and 0xffff'u64)))
  code = int(poll(files, 0'i32))
  if code == 0 and int32At(a, 2) != 0'i32 and not timedOut(t):
    if interrupted(t, true): code = -EINTR
    else: act = waitForFiles(t, files, timeLimit(int32At(a, 2), now))
    return
  for i in 0 ..< n:
    result = storeScalar(m.mem, toPointer(a[0]) + 8 * i + 6, 2, 2, number(int(cast[uint16](files[i].found))))
    if result.failed: return

proc newDescriptors(t: var Threads; m: Machine; f: CFn; a: Regs; code: var int): Failure =
  ## Two of them.
  var fds: array[2, int32] = [0'i32, 0'i32]
  var place = toPointer(a[0])
  case f
  of FnPipe: code = int(hostPipe(cast[pointer](addr fds[0]), 0'i32))
  of FnPipe2: code = int(hostPipe(cast[pointer](addr fds[0]), int32At(a, 1)))
  else:
    place = toPointer(a[3])
    code = int(hostSocketPair(int32At(a, 0), int32At(a, 1), int32At(a, 2), addr fds[0]))
  result = ok()
  if code == 0:
    for fd in fds: addInner t.files, fd
    result = storeInt(m, place, int(fds[0]))
    if not result.failed: result = storeInt(m, place + 4, int(fds[1]))

proc putSized(m: Machine; place, sizePlace: Pointer; data: Buffer; room, size: int): Failure =
  ## An address or option, cut to the room the program has, and its real size.
  result = put(m, place, data, min(room, size))
  if not result.failed: result = storeInt(m, sizePlace, size)

proc receivesAll(t: Threads; f: CFn; a: Regs): bool =
  ## With MSG_WAITALL a stream waits until all bytes are there.
  let flags = flagsOf(f, a)
  if (flags and uint64(WaitAll)) == 0'u64 or (flags and Peek) != 0'u64: return false
  if f != FnRecv and (f != FnRecvFrom or a[4].bits != 0'u64): return false
  result = t.list[t.current].moved > 0 or mayBlock(t, f, a) and kindOf(int32At(a, 0)) == Stream

proc receiveAll(t: var Threads; m: Machine; f: CFn; a: Regs; code: var int; act: var Action): Failure =
  let me = t.current
  let n = cast[int](a[2].bits)
  let flags = (int32At(a, 3) and not int32(WaitAll)) or int32(DontWait)
  result = ok()
  while true:
    let done = t.list[me].moved
    let p = toPointer(a[1]) + done
    let room = roomAt(m, p, n - done)
    var message = buffer(room)
    clearErrno()
    let got = hostReceive(int32At(a, 0), data(message), room, flags, nil, nil)
    if got < 0 and hostErrno()[] == int32(EAGAIN):
      act = waitForFile(t, f, a)
      return
    code = if got < 0 and done == 0: got else: done
    if got <= 0: return
    result = put(m, p, message, min(got, room))
    if result.failed: return
    code = done + got
    t.list[me].moved = code
    if code >= n: return

proc receive(m: Machine; a: Regs; address: nil pointer; size: nil ptr uint32; code: var int): Failure =
  ## `recv` and `recvfrom`
  let n = roomAt(m, toPointer(a[1]), cast[int](a[2].bits))
  var message = buffer(n)
  code = hostReceive(int32At(a, 0), data(message), n, int32At(a, 3), address, size)
  result = if code > 0: put(m, toPointer(a[1]), message, min(code, n)) else: ok()

proc fillAddress(m: Machine; f: CFn; a: Regs; code: var int): Failure =
  ## The calls that give the program an address, or an option, and its size.
  let fd = int32At(a, 0)
  var at = 1
  if f == FnRecvFrom: at = 4
  elif f == FnGetSockOpt: at = 3
  var room = 0
  result = ok()
  let wanted = a[at].bits != 0'u64
  if wanted: result = loadInt(m, toPointer(a[at+1]), room)
  if result.failed: return
  if room < 0:
    code = -EINVAL
    return
  room = min(room, 65536)
  var value = buffer(room)
  var size = uint32(room)
  var p: nil pointer = nil
  var sizeAt: nil ptr uint32 = nil
  if wanted:
    p = data(value)
    sizeAt = addr size
  case f
  of FnAccept: code = int(hostAccept(fd, p, sizeAt, 0'i32))
  of FnAccept4: code = int(hostAccept(fd, p, sizeAt, int32At(a, 3)))
  of FnGetSockName: code = int(hostSocketName(fd, p, sizeAt))
  of FnGetPeerName: code = int(hostPeerName(fd, p, sizeAt))
  of FnGetSockOpt: code = int(hostGetOption(fd, int32At(a, 1), int32At(a, 2), p, sizeAt))
  of FnRecvFrom: result = receive(m, a, p, sizeAt, code)
  else: result = misplaced(f)
  if code >= 0 and wanted and not result.failed:
    result = putSized(m, toPointer(a[at]), toPointer(a[at+1]), value, room, int(size))

proc fetchPart(m: Machine; p: Pointer; n: int; dest: var Buffer): Failure =
  dest = buffer(0)
  result = ok()
  if n != 0: result = fetch(m, p, n, dest)

proc fetchAddress(m: Machine; p: Pointer; size: int; dest: var Buffer): Failure =
  ## A `struct sockaddr`. The system ignores some bytes, so those may have no value.
  const
    LocalFamily = 1
    PathAt = 2
  dest = buffer(size)
  result = if size > 0: checkRead(m.mem, p, size) else: ok()
  if result.failed: return
  touch m, p, size, false
  var family = 0
  var needed = size
  for i in 0 ..< size:
    var b = number(0)
    result = loadScalar(m.mem, p + i, 1, 1, b)
    if result.failed: return
    let isLength = defined(macosx) and i == 0      # the system sets it
    if not b.init and i < needed and not isLength: return peekPart(m, p + i, 1, b)
    if b.init: dest[i] = uint8(b.bits and 0xff'u64)
    if i == 1:
      family = if defined(macosx): int(dest[1]) else: int(dest[0]) or (int(dest[1]) shl 8)
      if family == 0: needed = 2
      elif family == int(Inet4): needed = 8
      elif family == int(Inet6): needed = 28
    elif family == LocalFamily and i > PathAt and i < needed and dest[i] == 0'u8 and dest[PathAt] != 0'u8:
      needed = i                                   # the end of the path

proc send(t: var Threads; m: Machine; f: CFn; a: Regs; code: var int; act: var Action): Failure =
  var message: Buffer = @[]
  var address: Buffer = @[]
  let n = cast[int](a[2].bits)
  result = fetchPart(m, toPointer(a[1]), n, message)
  let size = if f == FnSendTo and a[4].bits != 0'u64: int(a[5].bits and 0xffff'u64) else: 0
  if not result.failed and size > 0: result = fetchAddress(m, toPointer(a[4]), size, address)
  if result.failed: return
  var p: nil pointer = nil
  if size > 0: p = data(address)
  sendRest t, f, a, message, n, p, uint32(size), code, act

proc loadMessageParts*(m: Machine; message: Pointer; dest: var seq[IoPart]; fits: var bool): Failure =
  ## Of a `struct msghdr`. `fits` is false if there are more parts than the system takes.
  var list = number(0)
  var count = 0
  result = loadScalar(m.mem, message + 16, 8, 8, list)
  if not result.failed: result = loadInt(m, message + 24, count)
  if not result.failed and not list.init:
    result = failure(UninitUse, "sendmsg reads an uninitialised pointer", message.prov)
  fits = count >= 0 and uint64(count) <= MaxParts
  if not result.failed and fits: result = loadParts(m, toPointer(list), count, dest)

proc sendMessage(t: var Threads; m: Machine; a: Regs; code: var int; act: var Action): Failure =
  ## `struct msghdr`: the address, its size, the parts, their number, extra data, its size.
  let p = toPointer(a[1])
  var address = number(0)
  var size, extra = 0
  var fits = false
  var parts: seq[IoPart] = @[]
  var message: Buffer = @[]
  var target: Buffer = @[]
  result = loadScalar(m.mem, p, 8, 8, address)
  if not result.failed: result = loadInt(m, p + 8, size)
  if not result.failed: result = loadInt(m, p + 40, extra)
  if not result.failed: result = loadMessageParts(m, p, parts, fits)
  if result.failed: return
  if not address.init: return failure(UninitUse, "sendmsg reads an uninitialised pointer", p.prov)
  if extra != 0: return failure(Unsupported, "sendmsg with extra data")
  if not fits:
    code = -EINVAL
    return
  if address.bits == 0'u64: size = 0
  result = gather(m, parts, message)
  if not result.failed: result = fetchAddress(m, toPointer(address), size and 0xffff, target)
  if result.failed: return
  var to: nil pointer = nil
  if size > 0: to = data(target)
  sendRest t, FnSendMsg, a, message, message.len - 1, to, uint32(size), code, act

proc withAddress(m: Machine; f: CFn; a: Regs; code: var int): Failure =
  ## The calls that read an address or option.
  let at = if f == FnSetSockOpt: 3 else: 1
  let size = int(a[at+1].bits and 0xffff'u64)
  if f == FnSetSockOpt and not isPlainOption(int(int32At(a, 1)), int(int32At(a, 2))):
    return failure(Unsupported, "setsockopt with option " & $int32At(a, 2) & " of level " & $int32At(a, 1))
  var value: Buffer = @[]
  result = if f == FnSetSockOpt: fetchPart(m, toPointer(a[at]), size, value)
           else: fetchAddress(m, toPointer(a[at]), size, value)
  if result.failed: return
  let fd = int32At(a, 0)
  case f
  of FnBind: code = int(hostBind(fd, data(value), uint32(size)))
  of FnConnect: code = int(hostConnect(fd, data(value), uint32(size)))
  else: code = int(hostSetOption(fd, int32At(a, 1), int32At(a, 2), data(value), uint32(size)))

proc newDescriptor(t: var Threads; h: Host; f: CFn; a: Regs): int =
  case f
  of FnEpollCreate: result = int(hostEpollCreate(0'i32))
  of FnEpollCreate1: result = int(hostEpollCreate(int32At(a, 0)))
  of FnKqueue: result = int(hostKqueue())
  of FnEventFd: result = int(hostEventFd(uint32(a[0].bits and 0xffffffff'u64), int32At(a, 1)))
  else:
    if int32At(a, 0) notin TimerClocks: return -EINVAL
    result = int(hostEventFd(0'u32, int32At(a, 1)))
  if result >= 0:
    addInner t.files, int32(result)
    if f == FnTimerCreate:
      addTimer t.files, int32(result), (if int32At(a, 0) == 0'i32: h.realStart else: h.monotonicStart)

proc preallocate(m: Machine; a: Regs; code: var int): Failure =
  const StoreSize = 32   ## of `fstore_t`
  var store: Buffer = @[]
  result = fetch(m, toPointer(a[2]), StoreSize, store)
  if result.failed: return
  code = int(hostFcntl(int32At(a, 0), Preallocate, cast[int](data(store))))
  result = put(m, toPointer(a[2]), store, StoreSize)

proc fileControl(t: var Threads; m: Machine; a: Regs; n: int; code: var int): Failure =
  ## `fcntl`
  const DupFd = 0'i32
  let fd = visible(int32At(a, 0))
  let command = int32At(a, 1)
  if command == Preallocate and command > 0'i32 and n > 2: return preallocate(m, a, code)
  let isPipeSize = defined(linux) and (command == 1031'i32 or command == 1032'i32)
  if (command < DupFd or command > 4'i32) and command != DupFdCloexec and not isPipeSize:   # the others take a pointer
    return failure(Unsupported, "fcntl with command " & $command)
  code = int(hostFcntl(fd, command, (if n > 2: int(int32At(a, 2)) else: 0)))
  if code >= 0 and (command == DupFd or command == DupFdCloexec):
    copied t.files, fd, int32(code)
  result = ok()

proc putTimer(t: Threads; m: Machine; fd: int32; p: Pointer; now: int64; code: var int): Failure =
  ## `struct itimerspec`: the interval and the time that is left.
  var next = Never
  var start, interval = 0'i64
  result = ok()
  if not getTimer(t.files, fd, start, next, interval):
    code = -EINVAL
    return
  result = putTime(m, p, interval)
  if not result.failed: result = putTime(m, p + 16, (if next == Never: 0'i64 else: max(next - now, 1'i64)))

proc setTimer(t: var Threads; m: Machine; h: Host; a: Regs; now: int64; code: var int): Failure =
  let fd = int32At(a, 0)
  let wanted = toPointer(a[2])
  if a[3].bits != 0'u64: result = putTimer(t, m, fd, toPointer(a[3]), now, code)
  else: result = ok()
  var interval, left = 0'i64
  var validInterval, validTime = true
  if not result.failed: result = deadline(m, wanted, 0'i64, true, h, interval, validInterval)
  if not result.failed: result = deadline(m, wanted + 16, 0'i64, true, h, left, validTime)
  if result.failed: return
  var start, oldNext, oldInterval = 0'i64
  if not validInterval or not validTime or not getTimer(t.files, fd, start, oldNext, oldInterval):
    code = -EINVAL
  if code < 0: return
  let absolute = int32At(a, 1) != 0'i32
  let next = if left == 0'i64: Never elif absolute: left - start else: later(now, left)
  setTimer t.files, fd, next, interval

proc ioCall*(t: var Threads; m: Machine; h: var Host; f: CFn; a: Regs; n: int; now: int64; dest: var Scalar;
             act: var Action): Failure =
  act = Go
  var code = 0
  result = checkArgs(f, a, n)
  if result.failed: return
  if f in {FnAccept, FnAccept4, FnRecv, FnRecvFrom, FnSend, FnSendTo, FnSendMsg} and mustWait(t, f, a):
    if isCut(t): endWait t, m, h, dest
    else: act = waitForFile(t, f, a)
    return
  if f in {FnSend, FnSendTo, FnSendMsg, FnEpollCtl, FnKevent, FnConnect}: release t.races, t.current, AnyFile
  case f
  of FnEpollCreate, FnEpollCreate1, FnKqueue, FnEventFd, FnTimerCreate: code = newDescriptor(t, h, f, a)
  of FnEpollCtl: result = epollControl(t, m, a, code)
  of FnEpollWait: result = epollWait(t, m, a, now, code, act)
  of FnKevent: result = keventCall(t, m, h, a, now, code, act)
  of FnPoll: result = pollCall(t, m, a, now, code, act)
  of FnFcntl: result = fileControl(t, m, a, n, code)
  of FnTimerSet: result = setTimer(t, m, h, a, now, code)
  of FnTimerGet: result = putTimer(t, m, int32At(a, 0), toPointer(a[1]), now, code)
  of FnSocket: code = int(hostSocket(int32At(a, 0), int32At(a, 1), int32At(a, 2)))
  of FnListen: code = int(hostListen(int32At(a, 0), int32At(a, 1)))
  of FnShutdown: code = int(hostShutdown(int32At(a, 0), int32At(a, 1)))
  of FnPipe, FnPipe2, FnSocketPair: result = newDescriptors(t, m, f, a, code)
  of FnBind, FnConnect, FnSetSockOpt: result = withAddress(m, f, a, code)
  of FnSend, FnSendTo: result = send(t, m, f, a, code, act)
  of FnSendMsg: result = sendMessage(t, m, a, code, act)
  of FnRecv:
    result = if receivesAll(t, f, a): receiveAll(t, m, f, a, code, act) else: receive(m, a, nil, nil, code)
  of FnAccept, FnAccept4, FnRecvFrom, FnGetSockOpt, FnGetSockName, FnGetPeerName:
    result = if receivesAll(t, f, a): receiveAll(t, m, f, a, code, act) else: fillAddress(m, f, a, code)
  else: result = misplaced(f)
  if act == Wait: return
  finished t
  if code == -EINVAL or code == -EINTR:
    setErrno m, h, -code
    code = -1
  elif code < 0: keepErrno m, h
  if f in {FnAccept, FnAccept4, FnRecv, FnRecvFrom, FnEpollWait, FnKevent, FnPoll}: acquire t.races, t.current, AnyFile
  dest = number(code)

proc fileClock*(fd: int32): uint64 =
  ## A read of a pipe or file can only see what was written to the same one.
  let number = fileNumber(fd)
  if number == 0'u64: AnyFile else: AnyFile or (number shr 2) or 1'u64

proc noteFile*(t: var Threads; f: CFn; a: Regs; code: Scalar; file: uint64) =
  ## After a call. `read`, `write` and `close` order threads too. `file` is the `fileClock` of the descriptor.
  template releaseFile() {.untyped.} =
    release t.races, t.current, file
    if file != AnyFile: release t.races, t.current, AnyFile     # for `poll` and `epoll_wait`
  let fd = int32At(a, 0)
  case f
  of FnRead, FnReadv: acquire t.races, t.current, file
  of FnWrite, FnWritev: releaseFile()
  of FnClose:
    releaseFile()
    forget t.files, fd
  else:
    if int32Of(code) >= 0'i32: copied t.files, fd, int32Of(code)
