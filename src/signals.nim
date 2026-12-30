## Handlers for signals. The host tells lengi that a signal came, and the handler runs between two instructions of the
## program, see `enterHandler` in `eval.nim`. A thread that waits is interrupted for it. A signal that the program sends
## to itself does not go through the host, so its handler runs before the next instruction.
##
## SIGINT and SIGTERM end the program if it has no handler for them. lengi catches them, so that it can say where the
## program was, and ends by the same signal afterwards.

import std / tables
import platform, values, memory, code, cnames, transfer, externs

type
  Handler* = object
    target*: Scalar          ## the address of the proc
    restart*: bool           ## the interrupted call goes on instead of failing with EINTR
    once: bool               ## the default action comes back when the handler runs
    nested: bool             ## the same signal may interrupt it
    mask: uint64             ## the other signals that have to wait, one bit each
    flags: int               ## of `struct sigaction`, for a program that asks for the handler

  Running* = object
    ## A handler that has not returned. `depth` counts the frames of the thread with that of the handler.
    thread*, depth*: int
    blocked: uint64

  Signals* = object
    handlers: Table[int32, Handler]
    running*: seq[Running]
    used*: bool              ## the program has set a handler

const
  MaxSignal = 64
  StopSignals = [2'i32, 15'i32]   ## SIGINT and SIGTERM
  Impatient = 500_000_000'i64     ## nanoseconds

type
  HostHandler = proc (sig: int32) {.cdecl.}

proc hostSigaction(sig: int32; act, old: nil pointer): int32 {.importc: "sigaction", header: "<signal.h>".}
proc hostSetTimer(which: int32; wanted, old: nil pointer): int32 {.importc: "setitimer", header: "<sys/time.h>".}
proc hostSignal(sig: int32; handler: nil pointer) {.importc: "signal", header: "<signal.h>".}
proc hostKill(pid, sig: int32): int32 {.importc: "kill", header: "<signal.h>".}
proc hostGetpid(): int32 {.importc: "getpid", header: "<unistd.h>".}
proc hostExitNow(code: int32) {.importc: "_exit", header: "<unistd.h>".}
proc hostAlarm(seconds: uint32): uint32 {.importc: "alarm", header: "<unistd.h>".}

var hasStarted = false
var inherited = 0'u64      ## one bit for each signal that was ignored when lengi began
var arrived: array[MaxSignal + 1, int32]   ## 1 for the signals that wait for their handler
var some: int32               ## 1 when there may be any
var stopPlace: nil ptr int64  ## `Vm.stopAt`, the step where the program is stopped

var firstStop: int64          ## when the first signal of `StopSignals` came
var watching: bool            ## lengi catches `StopSignals`
var child: int32              ## the process that gets these signals too, see `passTo`

proc bit(sig: int32): uint64 {.inline.} = 1'u64 shl uint64(sig - 1'i32)

proc arrive(sig: int32) {.cdecl.} =
  {.cast(assumeSync).}:
    atomicStoreN(addr arrived[int(sig)], 1'i32, ATOMIC_SEQ_CST)
    atomicStoreN(addr some, 1'i32, ATOMIC_SEQ_CST)
    let place = stopPlace
    if place != nil: atomicStoreN(place, 0'i64, ATOMIC_SEQ_CST)

proc anyArrived*(): bool {.inline.} =
  {.cast(assumeSync).}: result = atomicLoadN(addr some, ATOMIC_SEQ_CST) != 0'i32

proc initSignals*(): Signals =
  ## The program inherits the signals that are ignored, for example by `nohup`. An earlier run may have ignored others.
  result = Signals(handlers: initTable[int32, Handler](), running: @[], used: false)
  var ignored = noHandler()
  ignored.target = number(1)
  {.cast(assumeSync).}:
    for sig in 1'i32 .. int32(MaxSignal):
      if not hasStarted and isIgnored(sig): inherited = inherited or bit(sig)
      if (inherited and bit(sig)) != 0'u64: result.handlers[sig] = ignored
    hasStarted = true

proc listen*(stopAt: ptr int64) =
  ## A signal sets `stopAt` to 0.
  {.cast(assumeSync).}:
    for sig in 1 .. MaxSignal: arrived[sig] = 0'i32
    some = 0'i32
    stopPlace = stopAt

proc noHandler*(): Handler =
  Handler(target: number(0), restart: false, once: false, nested: false, mask: 0'u64, flags: 0)

proc sendToSelf*(s: Signals; sig: int32): bool =
  ## False when the program has no handler for it, then the host does what is usual.
  let target = s.handlers.getOrDefault(sig, noHandler()).target.bits
  result = target != 0'u64
  if target > 1'u64: arrive sig

proc handlerOf*(s: Signals; sig: int32): Handler = s.handlers.getOrDefault(sig, noHandler())

proc hasHandler*(s: Signals; sig: int32): bool = handlerOf(s, sig).target.bits > 1'u64

proc blocked(s: Signals): uint64 =
  result = 0'u64
  for r in s.running: result = result or r.blocked

proc ready*(s: Signals): bool =
  ## A handler can run now.
  result = false
  if not anyArrived(): return
  let waiting = blocked(s)
  {.cast(assumeSync).}:
    for sig in 1'i32 .. int32(MaxSignal):
      if atomicLoadN(addr arrived[int(sig)], ATOMIC_SEQ_CST) != 0'i32 and (waiting and bit(sig)) == 0'u64: return true

proc take*(s: var Signals; dest: var Handler): int32 =
  ## The next signal whose handler can run, 0 if there is none.
  result = 0'i32
  let waiting = blocked(s)
  {.cast(assumeSync).}:
    atomicStoreN(addr some, 0'i32, ATOMIC_SEQ_CST)
    for sig in 1'i32 .. int32(MaxSignal):
      if atomicLoadN(addr arrived[int(sig)], ATOMIC_SEQ_CST) == 0'i32: continue
      atomicStoreN(addr some, 1'i32, ATOMIC_SEQ_CST)   # look again for the others and for a blocked one
      if (waiting and bit(sig)) != 0'u64 or result != 0'i32: continue
      atomicStoreN(addr arrived[int(sig)], 0'i32, ATOMIC_SEQ_CST)
      dest = s.handlers.getOrDefault(sig, noHandler())
      if dest.target.bits > 1'u64: result = sig

proc started*(s: var Signals; sig: int32; h: Handler; thread, depth: int) =
  s.running.add Running(thread: thread, depth: depth, blocked: h.mask or (if h.nested: 0'u64 else: bit(sig)))
  if h.once: s.handlers.del sig

proc setHost*(sig: int32; handler: uint64): int32 =
  ## 0 is the default action, 1 to ignore the signal. Errors of an instruction would be those of lengi itself. The signal
  ## ends a call of the host that waits.
  for error in ErrorSignals:
    if int(sig) == error and handler > 1'u64: return 0'i32
  var action = buffer(ActionSize)
  for i in 0 ..< 8: action[i] = uint8((handler shr uint64(8 * i)) and 0xff'u64)
  result = hostSigaction(sig, data(action), nil)

proc catchStop(sig: int32) {.cdecl.} =
  ## Both this process and its parent may pass on the same signal, so another one counts only if it comes later. Then
  ## lengi hangs, or somebody does not want to wait, and it ends at once.
  {.cast(assumeSync).}:
    let now = clockNow(MonotonicClock)
    if firstStop == 0'i64: firstStop = now
    if now - firstStop < Impatient: arrive sig
    else:
      hostSignal sig, nil
      discard hostKill(hostGetpid(), sig)

proc isIgnored(sig: int32): bool =
  ## By the process that started lengi, for example `nohup`.
  var old = buffer(ActionSize)
  discard hostSigaction(sig, nil, data(old))
  result = old[0] == 1'u8
  for i in 1 ..< 8: result = result and old[i] == 0'u8

proc catchHost(sig: int32) =
  let handler: HostHandler = catchStop
  discard setHost(sig, cast[uint64](handler))

proc catchStops*() =
  {.cast(assumeSync).}:
    firstStop = 0'i64
    watching = true
  for sig in StopSignals:
    if not isIgnored(sig): catchHost sig

proc stopSignal*(s: Signals): int32 =
  ## A signal has come that ends the program, or 0.
  result = 0'i32
  if not anyArrived(): return
  let waiting = blocked(s)
  {.cast(assumeSync).}:
    for sig in StopSignals:
      if atomicLoadN(addr arrived[int(sig)], ATOMIC_SEQ_CST) != 0'i32 and (waiting and bit(sig)) == 0'u64 and
          s.handlers.getOrDefault(sig, noHandler()).target.bits == 0'u64:
        atomicStoreN(addr arrived[int(sig)], 0'i32, ATOMIC_SEQ_CST)
        return sig

proc endBy*(sig: int32) =
  ## Ends lengi as the signal would have done it. The first process of a container ignores it.
  hostSignal sig, nil
  discard hostKill(hostGetpid(), sig)
  hostExitNow 128'i32 + sig

proc leaveStops*(s: Signals) =
  ## The program has ended. A signal that came too late for it ends lengi.
  let sig = stopSignal(s)
  {.cast(assumeSync).}: watching = false
  for other in StopSignals:
    if s.handlers.getOrDefault(other, noHandler()).target.bits == 0'u64 and not isIgnored(other):
      hostSignal other, nil
  if sig != 0'i32: endBy sig

proc signalName*(sig: int32): string = (if sig == 2'i32: "SIGINT" else: "SIGTERM")

proc pass(sig: int32) {.cdecl.} =
  {.cast(assumeSync).}:
    atomicStoreN(addr arrived[int(sig)], 1'i32, ATOMIC_SEQ_CST)
    if child > 0'i32: discard hostKill(child, sig)

proc passStops*() =
  ## Before a process is started that runs the program. It gets the signals that this one gets, and this one stays to
  ## show its output.
  {.cast(assumeSync).}: child = 0'i32
  let handler: HostHandler = pass
  for sig in StopSignals:
    if not isIgnored(sig): hostSignal sig, cast[pointer](handler)

proc passedStop*(): int32 =
  ## A signal that this process got since `passStops`, or 0.
  result = 0'i32
  {.cast(assumeSync).}:
    for sig in StopSignals:
      if atomicLoadN(addr arrived[int(sig)], ATOMIC_SEQ_CST) != 0'i32: return sig

proc passTo*(pid: int32) =
  ## The new process. A signal may have come since `passStops`.
  {.cast(assumeSync).}: child = pid
  let sig = passedStop()
  if sig != 0'i32 and pid > 0'i32: discard hostKill(pid, sig)

proc forgetStops*() =
  ## In the new process.
  for sig in StopSignals:
    if not isIgnored(sig): hostSignal sig, nil

proc install(s: var Signals; sig: int32; h: Handler; old: var Handler): int32 =
  old = s.handlers.getOrDefault(sig, noHandler())
  let arriveProc: HostHandler = arrive
  let isOwn = h.target.bits > 1'u64
  result = setHost(sig, (if isOwn: cast[uint64](arriveProc) else: h.target.bits))
  if result < 0'i32: return
  {.cast(assumeSync).}:
    if h.target.bits == 0'u64 and watching and StopSignals.find(sig) >= 0: catchHost sig
  if h.target.bits == 0'u64: s.handlers.del sig
  else: s.handlers[sig] = h
  s.used = s.used or isOwn

proc fetchHandler(m: Machine; p: Pointer; dest: var Handler): Failure =
  ## Of a `struct sigaction`.
  var flags = number(0)
  var mask = number(0)
  result = loadScalar(m.mem, p, 8, 8, dest.target)
  if not result.failed: result = loadScalar(m.mem, p + 8, MaskSize, MaskSize, mask)
  if not result.failed: result = loadScalar(m.mem, p + FlagsAt, 4, 4, flags)
  if result.failed: return
  if not dest.target.init or not flags.init or not mask.init:
    return failure(UninitUse, "sigaction reads an uninitialised value", p.prov)
  let f = int(flags.bits)
  if (f and SignalInfo) != 0: return failure(Unsupported, "a signal handler with SA_SIGINFO")
  let other = f and not (NoChildStop or RestartFlag or NoDefer or ResetHandler or Restorer)
  if other != 0: return failure(Unsupported, "sigaction with the flags " & $other)
  dest.restart = (f and RestartFlag) != 0
  dest.nested = (f and NoDefer) != 0
  dest.once = (f and ResetHandler) != 0
  dest.mask = mask.bits
  dest.flags = f or Restorer

proc putHandler(m: Machine; p: Pointer; h: Handler): Failure =
  result = fillBytes(m.mem, p, ActionSize, 0'u8)
  if not result.failed: result = storeScalar(m.mem, p, 8, 8, h.target)
  if not result.failed:
    result = storeScalar(m.mem, p + 8, MaskSize, MaskSize, Scalar(bits: h.mask, prov: NoAlloc, init: true))
  if not result.failed: result = storeScalar(m.mem, p + FlagsAt, 4, 4, number(h.flags))

proc sigaction(s: var Signals; m: Machine; a: Regs; code: var int): Failure =
  let sig = int32Of(a[0])
  var old = s.handlers.getOrDefault(sig, noHandler())
  result = ok()
  if a[1].bits != 0'u64:
    var h = noHandler()
    result = fetchHandler(m, toPointer(a[1]), h)
    if result.failed: return
    code = int(install(s, sig, h, old))
  else: code = int(hostSigaction(sig, nil, nil))     # is there such a signal?
  if a[2].bits != 0'u64 and code == 0:
    result = putHandler(m, toPointer(a[2]), old)

proc setTimer(m: Machine; a: Regs; code: var int): Failure =
  ## The time of the host: the signal comes from outside.
  const TimerSize = 32
  var wanted = buffer(TimerSize)
  var old = buffer(TimerSize)
  result = ok()
  if a[1].bits != 0'u64:
    for at in [0, 8, 16, 24]:   # seconds and microseconds, which may have unset bytes behind them
      let size = if at mod 16 == 0: 8 else: MicrosecondSize
      var part: Buffer = @[]
      result = fetch(m, toPointer(a[1]) + at, size, part)
      if result.failed: return
      for i in 0 ..< size: wanted[at + i] = part[i]
  code = int(hostSetTimer(int32Of(a[0]), (if a[1].bits != 0'u64: data(wanted) else: data(old)), data(old)))
  if code == 0 and a[2].bits != 0'u64: result = put(m, toPointer(a[2]), old, TimerSize)

proc signalCall*(s: var Signals; m: Machine; host: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  result = checkArgs(f, a, n)
  if result.failed: return
  var code = 0
  case f
  of FnSignal:
    let sig = int32Of(a[0])
    var old = noHandler()
    var h = noHandler()
    h.target = a[1]
    h.restart = true
    h.flags = RestartFlag or Restorer
    when not defined(macosx):
      if sig > 0'i32 and sig <= int32(MaxSignal): h.mask = bit(sig)     # as glibc does it
    code = int(install(s, sig, h, old))
    dest = if code < 0: number(-1) else: old.target
  of FnSigaction:
    result = sigaction(s, m, a, code)
    dest = number(code)
  of FnSetTimer:
    result = setTimer(m, a, code)
    dest = number(code)
  else: dest = number(int(hostAlarm(uint32(a[0].bits and 0xffffffff'u64))))
  if code < 0: keepErrno m, host
