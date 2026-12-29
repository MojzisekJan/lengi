## What lengi knows about pipes, sockets and epoll instances of the program. The descriptors are real ones of the host.
## The question here is who can make one of them ready. Both ends of a pipe belong to the program, so when all threads
## wait for pipes nothing can happen any more, and that is a deadlock. A network socket may get data from outside.
##
## A timerfd is an eventfd of the host, both give the reader a number of 8 bytes. lengi writes to it when the counted
## time of the program reaches the timer.

import std / tables
import values

type
  WaitFile* = object
    ## `struct pollfd`
    fd*: int32
    events*, found*: int16

  Watched = object
    ## An epoll instance and a descriptor that was added to it.
    poller, fd: int32

  Timer = object
    fd: int32
    start: int64             ## the time of its clock when the program started
    next, interval: int64    ## `next` is Never for a stopped timer, `interval` 0 for one that fires once

  Descriptors* = object
    inner: seq[int32]        ## the ones that only the program itself can make ready
    watched: seq[Watched]
    timers: seq[Timer]
    pointers: Table[uint64, AllocId]   ## what the program gave to epoll as its own data

const
  Never* = high(int64)
  Readable* = 1'i16
  Writable* = 4'i16

proc hostPoll(files: nil pointer; n: uint; timeout: int32): int32 {.importc: "poll", header: "<poll.h>".}
proc hostWrite(fd: int32; data: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc hostRead(fd: int32; data: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}

proc initDescriptors*(): Descriptors =
  Descriptors(inner: @[], watched: @[], timers: @[], pointers: initTable[uint64, AllocId]())

proc waitFile*(fd: int32; events: int16): WaitFile = WaitFile(fd: fd, events: events, found: 0'i16)

proc poll*(files: var seq[WaitFile]; timeout: int32): int32 =
  ## The number of ready files, `found` tells for what. The timeout is in milliseconds, -1 waits forever.
  if files.len > 0: hostPoll(cast[pointer](addr files[0]), uint(files.len), timeout)
  elif timeout > 0'i32: hostPoll(nil, 0'u, timeout)
  else: 0'i32

proc later*(time, wait: int64): int64 =
  ## The largest time below `Never` when the sum is too large.
  if wait >= Never - time: Never - 1'i64 else: time + wait

proc hasInner*(d: Descriptors): bool {.inline.} = d.inner.len > 0

proc addInner*(d: var Descriptors; fd: int32) = d.inner.add fd

proc shareAll*(d: var Descriptors) =
  ## After `fork` the other process has all of them too.
  d.inner = @[]

proc isInner*(d: Descriptors; fd: int32): bool =
  ## An epoll instance is as good as what it watches.
  result = d.inner.find(fd) >= 0
  if result:
    for w in d.watched:
      if w.poller == fd and not isInner(d, w.fd): return false

proc leadsTo(d: Descriptors; poller, fd: int32): bool =
  ## The epoll instance hears of the descriptor, maybe through another instance.
  result = false
  for w in d.watched:
    if w.poller == poller and (w.fd == fd or leadsTo(d, w.fd, fd)): return true

proc watch*(d: var Descriptors; poller, fd: int32) = d.watched.add Watched(poller: poller, fd: fd)

proc noteWatched*(d: var Descriptors; poller, fd: int32) =
  ## Once only, and for good: a kqueue drops a descriptor by itself after an event. Those of this process do not matter.
  if not isInner(d, fd) and not leadsTo(d, poller, fd): watch d, poller, fd

proc unwatch*(d: var Descriptors; poller, fd: int32) =
  for i in countdown(d.watched.len - 1, 0):
    if d.watched[i].poller == poller and d.watched[i].fd == fd: d.watched.delete i

proc forget*(d: var Descriptors; fd: int32) =
  for i in countdown(d.watched.len - 1, 0):
    if d.watched[i].poller == fd or d.watched[i].fd == fd: d.watched.delete i
  for i in countdown(d.timers.len - 1, 0):
    if d.timers[i].fd == fd: d.timers.delete i
  let at = d.inner.find(fd)
  if at >= 0: d.inner.delete at

proc copied*(d: var Descriptors; old, copy: int32) =
  ## By `dup`. What a copy of an epoll instance hears of is not known, so it counts as one that others can wake.
  if old == copy: return
  forget d, copy
  if not isInner(d, old): return
  for w in d.watched:
    if w.poller == old: return
  addInner d, copy

proc keepPointer*(d: var Descriptors; s: Scalar) =
  ## The kernel gives back the bits only.
  if s.prov != NoAlloc: d.pointers[s.bits] = s.prov

proc withPointer*(d: Descriptors; bits: uint64): Scalar =
  Scalar(bits: bits, prov: d.pointers.getOrDefault(bits, NoAlloc), init: true)

proc findTimer(d: Descriptors; fd: int32): int =
  result = d.timers.len - 1
  while result >= 0 and d.timers[result].fd != fd: dec result

proc addTimer*(d: var Descriptors; fd: int32; start: int64) =
  d.timers.add Timer(fd: fd, start: start, next: Never, interval: 0'i64)

proc hasTimers*(d: Descriptors): bool = d.timers.len > 0

proc getTimer*(d: Descriptors; fd: int32; start, next, interval: var int64): bool =
  let at = findTimer(d, fd)
  result = at >= 0
  if result:
    start = d.timers[at].start
    next = d.timers[at].next
    interval = d.timers[at].interval

proc setTimer*(d: var Descriptors; fd: int32; next, interval: int64) =
  ## What the timer has counted so far is forgotten.
  var count = 0'u64
  var file = @[waitFile(fd, Readable)]
  if poll(file, 0'i32) > 0'i32: discard hostRead(fd, cast[pointer](addr count), 8)
  let at = findTimer(d, fd)
  d.timers[at].next = next
  d.timers[at].interval = interval

proc runTimers*(d: var Descriptors; now: int64): bool =
  ## True when one fired.
  result = false
  for i in 0 ..< d.timers.len:
    let next = d.timers[i].next
    if next <= now:
      var count = 1'u64
      let interval = d.timers[i].interval
      if interval > 0'i64:
        let missed = (now - next) div interval
        count = uint64(missed + 1'i64)
        d.timers[i].next = later(next + missed * interval, interval)
      else: d.timers[i].next = Never
      discard hostWrite(d.timers[i].fd, cast[pointer](addr count), 8)
      result = true

proc nextTimer*(d: Descriptors; files: seq[WaitFile]): int64 =
  ## When the first of the timers fires that a thread waiting for these files would notice.
  result = Never
  for t in d.timers:
    for f in files:
      if f.fd == t.fd or leadsTo(d, f.fd, t.fd): result = min(result, t.next)
