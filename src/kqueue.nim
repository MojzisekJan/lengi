## `kevent` of macOS. The kernel object is a real one, and like for epoll a thread that waits does not stop the others.
## On Linux no program gets here, because `cnames.nim` does not know the names there.

import platform, values, memory, code, transfer, externs, descriptors, threads

const
  EventSize = 32         ## of `struct kevent`
  FilterPlace = 8
  DataPlace = 24         ## `udata`
  Filters = [-1, -2, -10]   ## EVFILT_READ, EVFILT_WRITE and EVFILT_USER, the ones that no clock or process fires
  UserFilter = -10

proc filterOf(events: Buffer; at: int): int =
  int(cast[int16](uint16(events[at + FilterPlace]) or (uint16(events[at + FilterPlace + 1]) shl 8'u16)))

proc number64(events: Buffer; at: int): uint64 =
  result = 0'u64
  for i in 0 ..< 8: result = result or (uint64(events[at + i]) shl uint64(8 * i))

proc submit(t: var Threads; m: Machine; ep: int32; p: Pointer; n: int; events: var Buffer): Failure =
  ## Reads the changes and notes what lengi has to know about them.
  result = fetch(m, p, n * EventSize, events)
  if result.failed: return
  for i in 0 ..< n:
    let at = i * EventSize
    let filter = filterOf(events, at)
    if filter notin Filters: return failure(Unsupported, "kevent with the filter " & $filter)
    var user = number(0)
    if tryLoad(m.mem, p + at + DataPlace, 8, 8, user): keepPointer t.files, user
    if filter != UserFilter: noteWatched t.files, ep, int32(number64(events, at) and 0x7fffffff'u64)

proc deliver(t: Threads; m: Machine; p: Pointer; n: int; events: Buffer): Failure =
  result = ok()
  for i in 0 ..< n:
    let at = i * EventSize
    var event = buffer(EventSize)
    for k in 0 ..< EventSize: event[k] = events[at + k]
    result = put(m, p + at, event, EventSize)
    if not result.failed:
      result = storeScalar(m.mem, p + at + DataPlace, 8, 8, withPointer(t.files, number64(events, at + DataPlace)))
    if result.failed: return

proc keventCall*(t: var Threads; m: Machine; h: var Host; a: Regs; now: int64; code: var int;
                 act: var Action): Failure =
  ## The changes are made at the first try only, later ones ask for events.
  const Most = 1_000_000
  let ep = int32Of(a[0])
  let most = int(int32Of(a[4]))
  var changes: Buffer = buffer(0)
  var count = 0
  var wakeAt = Never
  var valid = true
  result = deadline(m, toPointer(a[5]), now, true, h, wakeAt, valid)
  if result.failed: return
  if isFirstTry(t): count = int(int32Of(a[2]))
  if not valid or most < 0 or most > Most or count < 0 or count > Most:
    code = -EINVAL
    return
  if count > 0: result = submit(t, m, ep, toPointer(a[1]), count, changes)
  if result.failed: return
  var events = buffer(most * EventSize)
  code = int(hostKevent(ep, data(changes), int32(count), data(events), int32(most)))
  if code == 0 and most > 0 and wakeAt > now and not timedOut(t):
    if interrupted(t, true): code = -EINTR
    else: act = waitForFiles(t, @[waitFile(ep, Readable)], wakeAt)
  elif code > 0: result = deliver(t, m, toPointer(a[3]), code, events)
