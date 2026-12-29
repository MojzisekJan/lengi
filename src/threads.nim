## Threads, locks and time of the program. All threads run in one host thread, one at a time. A thread that has to
## wait does its call again when it is woken, `phase` tells what happened since. The random numbers come from the
## seed, so the same seed gives the same run. Time is counted, not measured: a step takes a fixed time, and when all
## threads wait the clock jumps to the next one that wakes up. If none has a time limit, it is a deadlock.

import std / tables
import platform, values, memory, code, cnames, externs, races, lockorder, descriptors, signals, orders, switches

type
  Action* = enum
    Go,       ## the call is done
    Wait,     ## the thread waits and calls again
    Pass      ## the call is done, another thread may run

  WaitFor* = enum
    Nothing, OnFutex, OnMutex, OnRwLock, OnCond, OnThread, OnSleep, OnOnce, OnFile,
    InLoop,      ## for a value that nobody will write, see `Loop` in orders.nim
    Ended

  Creator* = nil ptr ProcObj     ## nil for the main thread

  Phase = enum
    Fresh, Waiting, Woken, TimedOut,
    Restarted, Interrupted    ## by a signal, with and without SA_RESTART

  Thread* = object
    waits*: WaitFor
    address: uint64          ## of the lock or futex it waits for
    bits: uint64             ## the bit set of FUTEX_WAIT_BITSET, all bits for any other wait
    target: int              ## the thread it joins
    wakeAt: int64            ## high(int64): never
    phase: Phase
    files: seq[WaitFile]     ## that it waits for
    until: int64             ## the time limit of a call that waits for files
    moved*: int              ## the bytes that a call has sent or received before it had to wait
    retry*: bool             ## the call where it waited has to be done again
    joined, detached: bool
    pausedUntil: int64       ## in steps, others run first, see `pause`
    ofLibrary: bool          ## the standard library created it, for example for its thread pool
    gone: bool               ## it runs in the parent process only
    result*: Scalar
    tls*: seq[Pointer]       ## its thread variables, by the index in `Machine.threadVars`
    errno*: Pointer
    steps: int64             ## that it ran, up to its last turn
    operations: int          ## the atomic ones, counted for `plan`
    wakes: int               ## how often it has woken others
    creator*: Creator        ## and `creatorPc`: where it was created
    creatorPc*: int

  Interrupt = object
    ## What the call has to know that is done again after the handler of a signal.
    thread, depth: int
    phase: Phase
    until: int64
    moved: int

  Mutex = object
    owner: int               ## -1: free
    count: int
    kind: int

  RwLock = object
    place: Pointer
    writer: int              ## -1: none
    readers: seq[int]
    sites: seq[Site]         ## where each reader took it, or the writer
    destroyed: bool

  Threads* = object
    list*: seq[Thread]       ## 0 is the main thread. Ended ones stay.
    current*: int
    alive*: int
    living: seq[int]        ## the threads that have not ended, in the order of their creation
    races*: Races
    circle*: seq[Request]    ## of the locks that were found in different orders
    files*: Descriptors
    fromOutside*: bool       ## another process or a signal may do something, so waiting takes real time
    interrupts: seq[Interrupt]
    turns: int               ## how often a thread was chosen
    turnStart: int64         ## the step where the running thread got its turn
    skipped: int64           ## the time nobody ran, in nanoseconds
    rests*: int32            ## how often nobody ran
    random: uint64
    mutexes: Table[uint64, Mutex]
    rwLocks: Table[uint64, RwLock]
    onces: Table[uint64, int]     ## -1: done, else the thread that runs the proc
    orders*: Orders          ## for `--all-orders`
    plan*: Plan              ## for a run that follows the choices of another one, or writes them down
    why*: ChoiceKind         ## the scheduler is asked for this reason
    lets*: bool              ## the thread wants others to go on
    again: int               ## 1 if it was stopped before a call that is counted once more
    patientFrom: int64       ## the step from which the running thread may go on for `Patience`

const
  Patience = 20_000'i64        ## steps, see `stepsToStop`
  FirstId = 0x7000_0000        ## of `pthread_t`
  StepTime = 20'i64            ## nanoseconds
  LongestPause = 11            ## as a power of two, times 16 steps
  LookAgain = 50'i64           ## milliseconds, for a signal that came just before the wait
  SignalCame* = -2
  EPERM = 1
  EBUSY = 16
  Destroyed = -1
  AnyBits = 0xffff_ffff'u64

proc newThread(creator: Creator; pc: int): Thread =
  Thread(waits: Nothing, address: 0'u64, bits: AnyBits, target: -1, wakeAt: Never, phase: Fresh,
         files: @[], until: Never, moved: 0, retry: false, joined: false,
         detached: false, pausedUntil: 0'i64, ofLibrary: false, gone: false, result: number(0), tls: @[],
         errno: nilPointer(), steps: 0'i64, operations: 0, wakes: 0, creator: creator,
         creatorPc: pc)

proc initThreads*(seed: int; settings: OrderSettings): Threads =
  result = Threads(list: @[newThread(nil, 0)],
          current: 0, alive: 1, living: @[0], races: initRaces(), circle: @[], files: initDescriptors(),
          fromOutside: false, interrupts: @[],
          skipped: 0'i64, rests: 0'i32, turns: 0, turnStart: 0'i64,
          random: uint64(seed) * 0x9e3779b97f4a7c15'u64 + 0x2545f4914f6cdd1d'u64,
          mutexes: initTable[uint64, Mutex](), rwLocks: initTable[uint64, RwLock](), onces: initTable[uint64, int](),
          orders: initOrders(settings), plan: initPlan(nil), why: OnTurn, lets: false, again: 0, patientFrom: 0'i64)
  if settings.mode != Off: addThread result.orders

proc below*(t: var Threads; n: int): int =
  ## A random number from 0 to n - 1 (splitmix64).
  if t.orders.mode != Off: return pick(t.orders, n)
  t.random += 0x9e3779b97f4a7c15'u64
  var x = t.random
  x = (x xor (x shr 30'u64)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27'u64)) * 0x94d049bb133111eb'u64
  result = int((x xor (x shr 31'u64)) mod uint64(n))

proc elapsed*(t: Threads; steps: int64): int64 {.inline.} = t.skipped + steps * StepTime

proc processorTime*(steps: int64): int64 {.inline.} =
  ## Of all threads together. Waiting does not count.
  steps * StepTime

proc threadSteps*(t: Threads; steps: int64): int64 {.inline.} =
  ## Of the running thread.
  t.list[t.current].steps + steps - t.turnStart

proc threadTime*(t: Threads; steps: int64): int64 {.inline.} =
  ## Processor time of the running thread.
  threadSteps(t, steps) * StepTime

proc placeOf*(t: Threads; steps: int64): int {.inline.} =
  ## Of the running thread, for its choices.
  int(t.list[t.current].steps + steps - t.turnStart) + t.list[t.current].operations

proc countOperation*(t: var Threads) = inc t.list[t.current].operations

proc decide*(t: var Threads; steps: int64; kind: ChoiceKind; bySeed: int): int =
  ## One of several results of an operation, 0 is the usual one.
  choose(t.plan, t.current, placeOf(t, steps), kind, 0, bySeed)

proc stopsHere*(t: Threads; steps: int64): bool = stopsBefore(t.plan, t.current, placeOf(t, steps))

proc stepsToStop*(t: var Threads; steps: int64): int64 =
  ## Until the plan stops the running thread, or until it has run for so long that it may wait in a loop for others.
  result = max(Patience - (steps - t.patientFrom), 2'i64)
  let place = placeOf(t, steps)
  let stop = nextStop(t.plan, t.current, place)
  if stop >= 0: result = min(result, int64(stop - place))

proc passStop*(t: var Threads; steps: int64; again: bool) =
  ## The running thread has come to a stop at a jump, or at a call that it will do again.
  if t.plan.way != Followed: return
  discard nextStop(t.plan, t.current, placeOf(t, steps) + ord(again))

proc stopped*(t: var Threads; steps: int64; again: bool) =
  ## The scheduler is asked because of this stop.
  t.why = OnStop
  t.again = ord(again)
  if t.plan.way == Followed and steps + int64(ord(again)) - t.patientFrom >= Patience: t.lets = true

proc turn*(t: var Threads; next: int; steps: int64) =
  ## From now on `next` runs.
  t.list[t.current].steps += steps - t.turnStart
  t.turnStart = steps
  t.current = next

proc wakeUp(t: var Thread; phase: Phase) =
  t.waits = Nothing
  t.wakeAt = Never
  t.phase = phase

proc wakeSleepers(t: var Threads; now: int64) =
  for k in 0 ..< t.living.len:
    let i = t.living[k]
    if t.list[i].wakeAt <= now: wakeUp t.list[i], TimedOut

proc checkFiles(t: var Threads; timeout: int32): bool =
  ## Wakes the threads whose files are ready. True when there were any.
  var files: seq[WaitFile] = @[]
  for i in t.living:
    if t.list[i].waits == OnFile:
      for f in t.list[i].files: files.add f
  result = poll(files, timeout) > 0'i32
  if not result: return
  var at = 0
  for i in t.living:
    if t.list[i].waits == OnFile:
      for _ in 0 ..< t.list[i].files.len:
        if files[at].found != 0'i16: wakeUp t.list[i], Woken
        inc at

proc waitOutside(t: var Threads; first, now: int64) =
  ## Only something outside of this process can wake a thread before `first`, and that takes real time.
  var ms = if first == Never: -1'i64 else: min((first - now) div 1_000_000'i64 + 1'i64, 1_000_000_000'i64)
  if t.fromOutside and (ms < 0'i64 or ms > LookAgain): ms = LookAgain
  let before = clockNow(MonotonicClock)
  discard checkFiles(t, int32(ms))
  inc t.rests
  t.skipped += min(clockNow(MonotonicClock) - before, first - now)

proc pause*(t: var Threads; steps: int64) =
  ## The running thread stands still, mostly for a short time and sometimes long enough for all the work of another one.
  ## That finds a wake-up that is lost because the waiting thread is not there yet.
  let time = 16'i64 shl below(t, LongestPause)
  t.list[t.current].pausedUntil = steps + time

proc isReady(t: Threads; i: int; steps: int64): bool =
  t.list[i].waits == Nothing and t.list[i].pausedUntil <= steps

proc usualNext(t: Threads): int =
  ## Without a choice: the running thread goes on, or the next one that can. -1 if there is none.
  if not t.lets and t.list[t.current].waits == Nothing: return t.current
  result = -1
  for i in t.living:
    if t.list[i].waits != Nothing: continue
    if i > t.current: return i
    if result < 0: result = i

proc anyReady(t: var Threads; steps: int64): int =
  ## One of the threads that can run, or -1. A thread with a pause runs only if there is no other one.
  var limit = steps
  var ready = 0
  for i in t.living:
    if isReady(t, i, limit): inc ready
  if ready == 0:
    limit = high(int64)
    for i in t.living:
      if isReady(t, i, limit): inc ready
  result = -1
  if ready == 0: return
  var k = below(t, ready)
  for i in t.living:
    if isReady(t, i, limit):
      if k == 0: return i
      dec k

proc chooseReady(t: var Threads; steps: int64): int =
  if t.plan.way == BySeed: return anyReady(t, steps)
  let usual = usualNext(t)
  if usual < 0: return -1
  let place = placeOf(t, steps) + (if t.why == OnStop: t.again else: 0)
  let bySeed = if t.plan.way == Recorded: anyReady(t, steps) else: usual
  result = choose(t.plan, t.current, place, t.why, usual, bySeed)
  if result >= t.list.len or t.list[result].waits != Nothing: result = usual

proc passTime(t: var Threads; steps: int64; signals: bool): bool =
  ## Nobody can run. The clock goes on to the next event. False when there is none. With `signals` a handler may still
  ## come and end the wait of a thread, but it cannot release a lock.
  var first = Never
  var outside = false
  for i in t.living:
    first = min(first, t.list[i].wakeAt)
    outside = outside or signals and t.list[i].waits in {OnFile, OnSleep, OnFutex}
    if t.list[i].waits == OnFile:
      first = min(first, nextTimer(t.files, t.list[i].files))
      for f in t.list[i].files: outside = outside or not isInner(t.files, f.fd)
  result = outside or first != Never
  if outside or t.fromOutside and result: waitOutside t, first, elapsed(t, steps)
  elif result:
    inc t.rests
    t.skipped = first - steps * StepTime

proc nextThread*(t: var Threads; s: Signals; steps: int64): int =
  ## The thread that runs now, or -1 when all wait for each other, or SignalCame.
  const CheckFiles = 16
  inc t.turns
  if t.turns mod CheckFiles == 0: discard checkFiles(t, 0'i32)
  while true:
    if ready(s): return SignalCame
    wakeSleepers t, elapsed(t, steps)
    if runTimers(t.files, elapsed(t, steps)): discard checkFiles(t, 0'i32)
    result = chooseReady(t, steps)
    if result >= 0:
      if t.lets or result != t.current: t.patientFrom = steps
      t.lets = false
      t.why = OnTurn
      return
    if not checkFiles(t, 0'i32) and not passTime(t, steps, s.used): return

proc suspend(t: var Threads; what: WaitFor; address: uint64; wakeAt = Never): Action =
  let me = t.current
  t.list[me].waits = what
  t.list[me].address = address
  t.list[me].wakeAt = wakeAt
  t.list[me].retry = true
  result = Wait

proc waitForFiles*(t: var Threads; files: seq[WaitFile]; until: int64): Action =
  ## `until` counts only for the first of several tries of a call.
  let me = t.current
  if t.list[me].phase == Fresh: t.list[me].until = until
  t.list[me].phase = Waiting
  t.list[me].files = files
  result = suspend(t, OnFile, 0'u64, t.list[me].until)

proc sleepUntil*(t: var Threads; time: int64): Action = suspend(t, OnSleep, 0'u64, time)

proc hasTimers*(t: Threads): bool = hasTimers(t.files)

proc forked*(t: var Threads; isChild: bool) =
  ## Only the thread that called `fork` lives on in the child.
  t.fromOutside = true
  shareAll t.files
  if not isChild: return
  leave t.plan
  for i in t.living:
    if i != t.current:
      t.list[i].waits = Ended
      t.list[i].gone = true
  t.living = @[t.current]
  t.alive = 1

proc interrupted*(t: Threads; always = false): bool =
  ## The wait of the running call has to end with EINTR. `always`: SA_RESTART makes no difference for it.
  let phase = t.list[t.current].phase
  result = phase == Interrupted or always and phase == Restarted

proc receiver*(t: Threads): int =
  ## The thread that runs the handler of a signal.
  if t.list[t.current].waits == Nothing: t.current
  elif t.list[0].waits != Ended: 0
  else: t.living[0]

proc interrupt*(t: var Threads; depth: int; restart: bool): bool =
  ## Before the running thread enters a handler. True when it has to do the call again where it waited, then `resume`
  ## gives back what the call knew.
  let me = t.current
  result = t.list[me].retry
  if not result: return
  t.list[me].retry = false
  case t.list[me].waits
  of Nothing: discard
  of OnFile, OnSleep, OnFutex: wakeUp t.list[me], (if restart: Restarted else: Interrupted)
  of OnCond: wakeUp t.list[me], Woken
  else: wakeUp t.list[me], t.list[me].phase
  t.interrupts.add Interrupt(thread: me, depth: depth, phase: t.list[me].phase, until: t.list[me].until,
                               moved: t.list[me].moved)
  t.list[me].phase = Fresh
  t.list[me].moved = 0

proc resume*(t: var Threads; depth: int) =
  let last = t.interrupts.len - 1
  if last < 0 or t.interrupts[last].thread != t.current or t.interrupts[last].depth != depth: return
  t.list[t.current].phase = t.interrupts[last].phase
  t.list[t.current].until = t.interrupts[last].until
  t.list[t.current].moved = t.interrupts[last].moved
  discard t.interrupts.pop()

proc timedOut*(t: Threads): bool = t.list[t.current].phase == TimedOut

proc isFirstTry*(t: Threads): bool = t.list[t.current].phase == Fresh
  ## The running call has not waited yet.

proc finished*(t: var Threads) =
  ## The call that waited is done.
  t.list[t.current].phase = Fresh
  t.list[t.current].moved = 0

proc wokenInOrder(t: var Threads; i: int; hadLimit: bool) =
  ## With a time limit the thread could have gone on before.
  if not hadLimit:
    let p = t.orders.points[i]
    woken t.orders, i, p

proc wake(t: var Threads; what: WaitFor; address: uint64; most: int; bits = AnyBits): int =
  ## Wakes up to `most` threads in random order and returns their number.
  var found: seq[int] = @[]
  for i in t.living:
    if t.list[i].waits == what and t.list[i].address == address and (t.list[i].bits and bits) != 0'u64: found.add i
  result = 0
  inc t.list[t.current].wakes
  while result < most and found.len > 0:
    var k = if t.orders.mode != Off and most - result >= found.len: 0 else: below(t, found.len)
    if t.plan.way != BySeed: k = min(choose(t.plan, t.current, t.list[t.current].wakes, OnWake, 0, k), found.len - 1)
    let i = found[k]
    found.del k
    let hadLimit = t.list[i].wakeAt != Never
    t.list[i].waits = Nothing
    t.list[i].wakeAt = Never
    if t.orders.mode != Off: wokenInOrder t, i, hadLimit
    if what in {OnFutex, OnCond}: t.list[i].phase = Woken
    inc result

proc addThread*(t: var Threads; creator: Creator; pc: int; ofLibrary, detached: bool): int =
  result = t.list.len
  t.list.add newThread(creator, pc)
  t.list[result].ofLibrary = ofLibrary
  t.list[result].detached = detached
  inc t.alive
  t.living.add result
  if t.orders.mode != Off: addThread t.orders
  started t.races, t.current, result

proc threadId*(i: int): Scalar = number(FirstId + i)

proc endThread*(t: var Threads; value: Scalar) =
  ## Of the running thread.
  let me = t.current
  t.list[me].waits = Ended
  t.list[me].result = value
  dec t.alive
  t.living.delete t.living.find(me)
  for k in 0 ..< t.living.len:
    let i = t.living[k]
    if t.list[i].waits == OnThread and t.list[i].target == me: t.list[i].waits = Nothing

proc reason*(t: Threads; i: int): string =
  ## What a waiting thread waits for.
  case t.list[i].waits
  of OnFutex: result = "a futex"
  of OnMutex: result = "a mutex"
  of OnRwLock: result = "a read-write lock"
  of OnCond: result = "a condition variable"
  of OnThread: result = "the end of thread " & $t.list[i].target
  of OnOnce: result = "a pthread_once of another thread"
  of OnSleep: result = "the end of its sleep"
  of InLoop: result = "a value that no other thread will write. It reads the value again and again"
  of OnFile:
    result = "a file"
    if t.list[i].files.len > 0: result = "descriptor " & $t.list[i].files[0].fd
  of Nothing, Ended: result = "nothing"

proc threadName*(i: int): string =
  if i == 0: "the main thread" else: "thread " & $i

proc isEnded*(t: Threads; i: int): bool = t.list[i].waits == Ended

proc isWaiting*(t: Threads; i: int): bool = t.list[i].waits != Nothing

proc unfinished*(t: Threads): seq[int] =
  ## The threads that the program should have joined. Nobody can join a detached one, and those of the library are not
  ## the business of the program: the thread pool runs until the end.
  result = @[]
  for i in t.living:
    if i != 0 and not t.list[i].detached and not t.list[i].ofLibrary: result.add i

proc usable(m: Machine; p: Pointer; what: string; size: int; signs: openArray[uint64]): Failure =
  ## An error for memory that is too small for a lock or was never set up. On Linux all zero is the static initialiser.
  var s = number(0)
  result = checkRead(m.mem, p, size, 4)
  if not result.failed: result = loadScalar(m.mem, p, 4, 4, s)
  if result.failed: return
  if not s.init: return failure(UninitUse, what & " was not initialised", p.prov)
  when defined(macosx):
    if s.bits in signs: return
    result = if s.bits == 0'u64: failure(BadCall, what & " was not initialised, zeros are no valid value", p.prov)
             else: failure(Unsupported, what & " with the first word " & $s.bits)

proc setUp(m: Machine; p: Pointer; size: int; signs: openArray[uint64]): Failure =
  ## The memory of a new lock.
  result = fillBytes(m.mem, p, size, 0'u8)
  if not result.failed: result = storeScalar(m.mem, p, 4, 4, number(int(signs[1])))

proc isMarked(m: Machine; p: Pointer): bool =
  var s = number(0)
  result = not loadScalar(m.mem, p + MarkPlace, 4, 4, s).failed and s.init and s.bits == uint64(DestroyedMark)

proc staticKindAt(m: Machine; p: Pointer): int =
  ## The kind in the static initialiser, which can be the one of a recursive mutex.
  var s = number(0)
  result = 0
  if not loadScalar(m.mem, p + KindPlace, 4, 4, s).failed and s.init: result = staticKind(s.bits)

proc findMutex(t: var Threads; m: Machine; p: Pointer; dest: var Mutex): Failure =
  dest = t.mutexes.getOrDefault(p.address, Mutex(owner: -1, count: 0, kind: 0))
  if dest.kind == Destroyed:
    if isMarked(m, p): return failure(BadCall, "use of a destroyed mutex", p.prov)
    t.mutexes.del p.address      # it got the static initialiser again
  result = usable(m, p, "the mutex", MutexSize, MutexSigns)
  if not result.failed and not t.mutexes.hasKey(p.address):
    dest = Mutex(owner: -1, count: 0, kind: staticKindAt(m, p))

proc hangsNow(t: Threads): bool =
  ## The threads of the circle wait for each other already, and no other thread can run.
  result = true
  for i in t.living:
    if i != t.current and t.list[i].waits == Nothing: return false
  for i in 1 ..< t.circle.len:
    let other = t.circle[i]
    if t.list[other.thread].waits notin {OnFutex, OnMutex} or
        not isHeld(t.races.order, other.thread, other.held.lock.address): return false

proc guards(t: Threads): seq[uint64] =
  ## The read-write locks that the running thread holds, as `LockGraph` wants them.
  result = @[]
  if not t.races.active: return
  for place, x in pairs(t.rwLocks):
    if x.writer == t.current: result.add place
    elif x.readers.find(t.current) >= 0: result.add place + ReadOnly

proc wantLock*(t: var Threads; lock: Pointer; site: Site): Failure =
  ## The running thread may have to wait for the lock. A deadlock that is there already gets its own report.
  t.circle = @[]
  result = ok()
  if not holdsAny(t.races.order, t.current): return
  t.circle = request(t.races.order, t.current, lock, site, t.races.active, guards(t))
  if t.circle.len > 0 and not hangsNow(t):
    result = failure(LockOrder, "threads take these locks in different orders, so another run may end in a deadlock")

proc lock(t: var Threads; m: Machine; p: Pointer; wait: bool; site: Site; code: var int): Failure =
  ## `code` is -1 when the thread has to wait.
  var x = Mutex(owner: -1, count: 0, kind: 0)
  result = findMutex(t, m, p, x)
  if result.failed: return
  if wait:
    result = wantLock(t, p, site)
    if result.failed: return
  code = 0
  if x.owner < 0:
    x.owner = t.current
    x.count = 1
  elif x.owner == t.current and x.kind == Recursive: inc x.count
  elif not wait: code = EBUSY
  elif x.owner == t.current and x.kind == ErrorCheck: code = EDEADLK
  else: code = -1
  if code == 0:
    acquire t.races, t.current, p.address
    take t.races.order, t.current, p, site
  t.mutexes[p.address] = x

proc unlock(t: var Threads; m: Machine; p: Pointer; code: var int): Failure =
  var x = Mutex(owner: -1, count: 0, kind: 0)
  result = findMutex(t, m, p, x)
  if result.failed: return
  code = 0
  if x.owner != t.current:
    if x.kind == 0: return failure(BadCall, "unlock of a mutex that this thread does not hold", p.prov)
    code = EPERM
    return
  give t.races.order, t.current, p.address
  dec x.count
  if x.count == 0:
    x.owner = -1
    release t.races, t.current, p.address
    discard wake(t, OnMutex, p.address, high(int))
  t.mutexes[p.address] = x

proc mutexInit(t: var Threads; m: Machine; a: Regs): Failure =
  let p = toPointer(a[0])
  var kind = number(0)
  if a[1].bits != 0'u64:
    result = loadScalar(m.mem, toPointer(a[1]), 4, 4, kind)
    if result.failed: return
  destroyed t.races.order, p.address
  result = setUp(m, p, MutexSize, MutexSigns)
  t.mutexes[p.address] = Mutex(owner: -1, count: 0, kind: int(kind.bits and 3'u64))

proc mutexDestroy(t: var Threads; m: Machine; p: Pointer): Failure =
  var x = Mutex(owner: -1, count: 0, kind: 0)
  result = findMutex(t, m, p, x)
  if result.failed: return
  if x.owner >= 0: return failure(BadCall, "destroy of a locked mutex", p.prov)
  destroyed t.races.order, p.address
  t.mutexes[p.address] = Mutex(owner: -1, count: 0, kind: Destroyed)
  result = storeScalar(m.mem, p + MarkPlace, 4, 4, number(DestroyedMark))

proc deadline*(m: Machine; p: Pointer; now: int64; relative: bool; host: Host; dest: var int64;
              valid: var bool): Failure =
  ## Of a timespec, in the time of `elapsed`. A nil pointer means never. `valid`: the C library accepts the time.
  dest = Never
  valid = true
  if p.address == 0'u64: return ok()
  var sec = number(0)
  var nano = number(0)
  result = loadScalar(m.mem, p, 8, 8, sec)
  if not result.failed: result = loadScalar(m.mem, p + 8, 8, 8, nano)
  if result.failed: return
  if not sec.init or not nano.init: return failure(UninitUse, "the time is not initialised", p.prov)
  let s = cast[int64](sec.bits)
  valid = s >= 0'i64 and nano.bits < 1_000_000_000'u64
  if not valid: return
  if s > 9_200_000_000'i64: return
  let given = s * 1_000_000_000'i64 + cast[int64](nano.bits)
  dest = if relative: later(now, given) else: given - host.realStart

proc condWait(t: var Threads; m: Machine; a: Regs; wakeAt: int64; site: Site; code: var int; act: var Action): Failure =
  let me = t.current
  let p = toPointer(a[0])
  result = ok()
  if t.list[me].phase == Fresh:
    result = usable(m, p, "the condition variable", CondSize, CondSigns)
    if not result.failed: result = unlock(t, m, toPointer(a[1]), code)
    if result.failed or code != 0: return
    t.list[me].phase = Waiting
    act = suspend(t, OnCond, p.address, wakeAt)
  else:
    acquire t.races.order, me, p.address
    result = lock(t, m, toPointer(a[1]), true, site, code)
    if result.failed: return
    if code < 0: act = suspend(t, OnMutex, a[1].bits)
    else:
      code = if t.list[me].phase == TimedOut: ETIMEDOUT else: 0
      t.list[me].phase = Fresh

proc freeRwLock(): RwLock = RwLock(place: nilPointer(), writer: -1, readers: @[], sites: @[], destroyed: false)

proc readersOf(address: uint64): uint64 {.inline.} =
  ## What readers release goes only to the next writer, so it has a place of its own.
  address + ReadOnly

proc readLock(t: var Threads; p: Pointer; site: Site; code: var int) =
  var x = t.rwLocks.getOrDefault(p.address, freeRwLock())
  if x.writer == t.current: code = EDEADLK
  elif x.writer >= 0: code = -1
  else:
    x.readers.add t.current
    x.sites.add site
    x.place = p
    code = 0
    acquire t.races, t.current, p.address, ofLock = true
    t.rwLocks[p.address] = x

proc writeLock(t: var Threads; p: Pointer; site: Site; code: var int) =
  var x = t.rwLocks.getOrDefault(p.address, freeRwLock())
  if x.writer == t.current: code = EDEADLK
  elif x.writer >= 0 or x.readers.len > 0: code = -1
  else:
    x.writer = t.current
    x.sites = @[site]
    x.place = p
    code = 0
    acquire t.races, t.current, p.address, ofLock = true
    acquire t.races, t.current, readersOf(p.address), ofLock = true
    t.rwLocks[p.address] = x

proc rwUnlock(t: var Threads; p: Pointer): Failure =
  var x = t.rwLocks.getOrDefault(p.address, freeRwLock())
  result = ok()
  if x.writer == t.current:
    x.writer = -1
    x.sites = @[]
    release t.races, t.current, p.address, ofLock = true
  else:
    var i = 0
    while i < x.readers.len and x.readers[i] != t.current: inc i
    if i == x.readers.len:
      return failure(BadCall, "unlock of a read-write lock that this thread does not hold", p.prov)
    x.readers.del i
    x.sites.del i
    release t.races, t.current, readersOf(p.address), ofLock = true
  t.rwLocks[p.address] = x
  discard wake(t, OnRwLock, p.address, high(int))

proc ownLocks*(t: Threads): seq[HeldLock] =
  ## The locks of the C library that the running thread holds. Only this thread can release them.
  result = @[]
  for h in locksOf(t.races.order, t.current):
    if t.mutexes.getOrDefault(h.lock.address, Mutex(owner: -1, count: 0, kind: 0)).owner == t.current: result.add h
  for x in values(t.rwLocks):
    for i in 0 ..< x.sites.len:
      if x.writer == t.current or x.writer < 0 and x.readers[i] == t.current:
        result.add HeldLock(lock: x.place, site: x.sites[i])

proc rwDestroy(t: var Threads; m: Machine; p: Pointer): Failure =
  var x = t.rwLocks.getOrDefault(p.address, freeRwLock())
  if x.writer >= 0 or x.readers.len > 0: return failure(BadCall, "destroy of a locked read-write lock", p.prov)
  x.destroyed = true
  t.rwLocks[p.address] = x
  result = storeScalar(m.mem, p + MarkPlace, 4, 4, number(DestroyedMark))

proc rwLockCall(t: var Threads; m: Machine; f: CFn; p: Pointer; site: Site; code: var int; act: var Action): Failure =
  if f == FnRwLockInit:
    t.rwLocks[p.address] = freeRwLock()
    return setUp(m, p, RwLockSize, RwLockSigns)
  if t.rwLocks.getOrDefault(p.address, freeRwLock()).destroyed:
    if isMarked(m, p): return failure(BadCall, "use of a destroyed read-write lock", p.prov)
    t.rwLocks.del p.address     # it got the static initialiser again
  result = usable(m, p, "the read-write lock", RwLockSize, RwLockSigns)
  if result.failed: return
  case f
  of FnRwLockRead, FnRwLockTryRead: readLock t, p, site, code
  of FnRwLockWrite, FnRwLockTryWrite: writeLock t, p, site, code
  of FnRwLockUnlock: result = rwUnlock(t, p)
  else: result = rwDestroy(t, m, p)
  if f in {FnRwLockTryRead, FnRwLockTryWrite} and code == EDEADLK: code = OwnWriteLock
  elif f in {FnRwLockTryRead, FnRwLockTryWrite} and code != 0: code = EBUSY
  if code < 0: act = suspend(t, OnRwLock, p.address)

proc wakeOf*(address: uint64): uint64 {.inline.} =
  ## A wake-up orders the two threads, but it is not a release of the atomic variable at this address.
  address or 0x8000_0000_0000_0000'u64

proc futex(t: var Threads; m: Machine; h: var Host; a: Regs; n: int; now: int64; dest: var Scalar;
           act: var Action): Failure =
  let me = t.current
  let p = toPointer(a[0])
  let op = int(a[1].bits and 0x7f'u64)
  var bits = AnyBits
  if op == 9 or op == 10:   # FUTEX_WAIT_BITSET and FUTEX_WAKE_BITSET
    if n < 6 or not a[5].init: return failure(UninitUse, "a futex call without a bit set")
    bits = a[5].bits and AnyBits
    if bits == 0'u64:
      setErrno m, h, EINVAL
      dest = number(-1)
      return ok()
  futexFence t.races, me
  result = ok()
  case op
  of 0, 9:   # wait, wait until an absolute time
    if t.list[me].phase == Fresh:
      var v = number(0)
      result = loadScalar(m.mem, p, 4, 4, v)
      if result.failed: return
      if not v.init: return failure(UninitUse, "a futex wait reads an uninitialised value", p.prov)
      if v.bits != (a[2].bits and 0xffffffff'u64):
        setErrno m, h, EAGAIN
        dest = number(-1)
        return
      var wakeAt = Never
      if n > 3:
        # the absolute time of FUTEX_WAIT_BITSET is that of the monotonic clock
        if not a[3].init: return failure(UninitUse, "the time limit of a futex wait")
        var valid = true
        result = deadline(m, toPointer(a[3]), now, op == 0, h, wakeAt, valid)
        if result.failed: return
        if not valid:
          setErrno m, h, EINVAL
          dest = number(-1)
          return
        if op == 9 and wakeAt != Never and (a[1].bits and 256'u64) == 0'u64: wakeAt += h.realStart - h.monotonicStart
      t.list[me].phase = Waiting
      t.list[me].bits = bits
      act = suspend(t, OnFutex, p.address, wakeAt)
    else:
      let phase = t.list[me].phase
      if phase in {TimedOut, Interrupted, Restarted}:
        setErrno m, h, (if phase == TimedOut: ETIMEDOUT else: EINTR)
        dest = number(-1)
      else: acquire t.races, me, wakeOf(p.address)
      t.list[me].phase = Fresh
  of 1, 10:
    release t.races, me, wakeOf(p.address)
    dest = number(wake(t, OnFutex, p.address, int(a[2].bits and 0x7fffffff'u64), bits))
    act = Pass
  else: result = failure(Unsupported, "futex operation " & $op)

proc waitingFor(t: Threads; address: uint64): int =
  result = 0
  for i in t.living:
    if t.list[i].waits == OnFutex and t.list[i].address == address: inc result

proc ulock(t: var Threads; m: Machine; h: var Host; f: CFn; a: Regs; now: int64; dest: var Scalar;
           act: var Action): Failure =
  ## `__ulock_wait` and `__ulock_wake`, the futex of macOS. The time limit is in microseconds, 0 is none.
  const
    CompareAndWait = 1
    CompareAndWait64 = 5
    WakeAll = 0x100
    NoErrno = 0x100_0000     ## the result is the negative error, `errno` stays
    ENOENT = 2
  let me = t.current
  let p = toPointer(a[1])
  let op = int(a[0].bits and 0xffffffff'u64)
  let size = if (op and 0xff) == CompareAndWait64: 8 else: 4
  if (op and 0xff) notin [CompareAndWait, CompareAndWait64] or (op and not (0xff or WakeAll or NoErrno)) != 0:
    return failure(Unsupported, $f & " with the operation " & $op)
  futexFence t.races, me
  result = ok()
  var error = 0
  if f == FnUlockWake:
    release t.races, me, wakeOf(p.address)
    if wake(t, OnFutex, p.address, (if (op and WakeAll) != 0: high(int) else: 1)) == 0: error = ENOENT
    act = Pass
  elif t.list[me].phase == Fresh:
    var v = number(0)
    result = loadScalar(m.mem, p, size, size, v)
    if result.failed: return
    if not v.init: return failure(UninitUse, "__ulock_wait reads an uninitialised value", p.prov)
    if v.bits != a[2].bits: dest = number(waitingFor(t, p.address))
    else:
      let limit = int64(a[3].bits and 0xffffffff'u64) * 1000'i64
      t.list[me].phase = Waiting
      act = suspend(t, OnFutex, p.address, (if limit == 0'i64: Never else: now + limit))
  else:
    case t.list[me].phase
    of TimedOut: error = ETIMEDOUT
    of Interrupted, Restarted: error = EINTR
    else:
      acquire t.races, me, wakeOf(p.address)
      dest = number(waitingFor(t, p.address))
    t.list[me].phase = Fresh
  if error != 0:
    dest = number(if (op and NoErrno) != 0: -error else: -1)
    if (op and NoErrno) == 0: setErrno m, h, error

proc sleep(t: var Threads; m: Machine; h: var Host; a: Regs; now: int64; code: var int; act: var Action): Failure =
  let me = t.current
  result = ok()
  if t.list[me].phase == Fresh:
    var wakeAt = Never
    var valid = a[0].bits != 0'u64
    if valid: result = deadline(m, toPointer(a[0]), now, true, h, wakeAt, valid)
    if result.failed: return
    if not valid:
      setErrno m, h, (if a[0].bits == 0'u64: NoTime else: EINVAL)
      code = -1
      return
    t.list[me].phase = Waiting
    t.list[me].until = wakeAt
    act = suspend(t, OnSleep, 0'u64, wakeAt)
  else:
    let left = if interrupted(t, true): max(t.list[me].until - now, 0'i64) else: 0'i64
    t.list[me].phase = Fresh
    if left > 0'i64:   # else the time that is left stays as it was
      if a[1].bits != 0'u64: result = putTime(m, toPointer(a[1]), left)
      setErrno m, h, EINTR
      code = -1

proc sleepShort(t: var Threads; m: Machine; h: var Host; f: CFn; a: Regs; now: int64; code: var int;
                act: var Action) =
  ## `sleep` and `usleep`. An interrupted `sleep` gives the seconds that are left.
  let me = t.current
  let unit = if f == FnSleep: 1_000_000_000'i64 else: 1000'i64
  if t.list[me].phase == Fresh:
    t.list[me].phase = Waiting
    t.list[me].until = now + int64(a[0].bits and 0xffffffff'u64) * unit
    act = suspend(t, OnSleep, 0'u64, t.list[me].until)
    return
  let left = if interrupted(t, true): max(t.list[me].until - now, 0'i64) else: 0'i64
  t.list[me].phase = Fresh
  if left == 0'i64: return
  setErrno m, h, EINTR
  code = if f == FnSleep: int((left + unit div 2'i64) div unit) else: -1

proc threadIndex*(t: Threads; s: Scalar): int =
  result = int(s.bits) - FirstId
  if result < 0 or result >= t.list.len: result = -1

proc join(t: var Threads; m: Machine; a: Regs; code: var int; act: var Action): Failure =
  let other = threadIndex(t, a[0])
  result = ok()
  if other < 0: return failure(BadCall, "join of a thread that does not exist")
  if t.list[other].gone: return failure(BadCall, "join of a thread that `fork` has not copied")
  if t.list[other].joined: return failure(BadCall, "join of a thread that was already joined")
  if t.list[other].detached: return failure(BadCall, "join of a detached thread")
  if other == t.current: code = EDEADLK
  elif t.list[other].waits != Ended:
    t.list[t.current].target = other
    act = suspend(t, OnThread, 0'u64)
  else:
    t.list[other].joined = true
    joined t.races, t.current, other, t.alive == 1
    if a[1].bits != 0'u64: result = storeScalar(m.mem, toPointer(a[1]), 8, 8, t.list[other].result)

proc detach(t: var Threads; s: Scalar): Failure =
  let other = threadIndex(t, s)
  result = ok()
  if other < 0: return failure(BadCall, "detach of a thread that does not exist")
  if t.list[other].detached or t.list[other].joined:
    return failure(BadCall, "detach of a thread that was already joined or detached")
  t.list[other].detached = true

proc mustRunOnce*(t: var Threads; m: Machine; p: Pointer; act: var Action; run: var bool): Failure =
  ## pthread_once. When `run` is set the caller runs the proc and does the call again.
  run = false
  result = usable(m, p, "the pthread_once_t", 4, OnceSigns)
  if result.failed: return
  if not t.onces.hasKey(p.address):
    t.onces[p.address] = t.current
    run = true
  else:
    let who = t.onces.getOrDefault(p.address, -1)
    if who == t.current:
      t.onces[p.address] = -1
      release t.races, t.current, p.address
      discard wake(t, OnOnce, p.address, high(int))
    elif who >= 0: act = suspend(t, OnOnce, p.address)
    else: acquire t.races, t.current, p.address

proc checkedArgCount*(f: CFn): int =
  ## How many arguments of a call in `threadCall` must be initialised, from the first on. It can have more: the timeout
  ## of `FnFutex` depends on the operation.
  case f
  of FnSchedYield, FnGettid, FnPthreadSelf: 0
  of FnUsleep, FnSleep, FnPthreadDetach, FnAttrInit, FnAttrDestroy, FnRwAttrInit, FnRwAttrDestroy, FnMutexAttrInit, FnMutexAttrDestroy, FnMutexDestroy,
     FnMutexLock, FnMutexTryLock, FnMutexUnlock, FnCondAttrInit, FnCondAttrDestroy, FnCondInit, FnCondDestroy,
     FnCondSignal, FnCondBroadcast, FnRwLockInit, FnRwLockDestroy, FnRwLockRead, FnRwLockTryRead,
     FnRwLockWrite, FnRwLockTryWrite, FnRwLockUnlock: 1
  of FnAttrStack, FnAttrGetStack, FnCondTimedWait, FnFutex, FnUlockWake, FnPthreadAffinity, FnSchedAffinity: 3
  of FnUlockWait: 4
  else: 2

proc startsDetached*(m: Machine; attr: Pointer; dest: var bool): Failure =
  ## What the attributes of a new thread say, the default is no.
  dest = false
  result = ok()
  if attr.address == 0'u64: return
  var state = number(0)
  result = loadScalar(m.mem, attr, 4, 4, state)
  dest = state.bits == uint64(CreateDetached)

proc setType(m: Machine; a: Regs): Failure =
  storeScalar(m.mem, toPointer(a[0]), 4, 4, Scalar(bits: a[1].bits and 0xffffffff'u64, prov: NoAlloc, init: true))

const
  # in the attributes of a thread, whose first word is the state
  GuardAt = 16
  StackSizeAt = 24
  StackAt = 32

proc copyWord(m: Machine; source: Pointer; dest: Scalar): Failure =
  var x = unset()
  result = loadScalar(m.mem, source, 8, 8, x)
  if not result.failed: result = storeScalar(m.mem, toPointer(dest), 8, 8, x)

proc mutexCall(t: var Threads; m: Machine; h: Host; f: CFn; a: Regs; code: var int; act: var Action): Failure =
  let p = toPointer(a[0])
  result = ok()
  case f
  of FnMutexInit: result = mutexInit(t, m, a)
  of FnMutexDestroy: result = mutexDestroy(t, m, p)
  of FnMutexLock:
    result = lock(t, m, p, true, h.site, code)
    if code < 0: act = suspend(t, OnMutex, p.address)
  of FnMutexTryLock: result = lock(t, m, p, false, h.site, code)
  of FnMutexUnlock:
    result = unlock(t, m, p, code)
    act = Pass
  else: result = failure(Unsupported, "C function " & $f)

proc conditionCall(t: var Threads; m: Machine; h: Host; f: CFn; a: Regs; now: int64; code: var int;
                   act: var Action): Failure =
  let p = toPointer(a[0])
  result = ok()
  case f
  of FnCondInit: result = setUp(m, p, CondSize, CondSigns)
  of FnCondDestroy: result = usable(m, p, "the condition variable", CondSize, CondSigns)
  of FnCondSignal, FnCondBroadcast:
    result = usable(m, p, "the condition variable", CondSize, CondSigns)
    release t.races.order, t.current, p.address
    discard wake(t, OnCond, p.address, (if f == FnCondSignal: 1 else: high(int)))
    act = Pass
  of FnCondWait: result = condWait(t, m, a, Never, h.site, code, act)
  of FnCondTimedWait:
    var wakeAt = Never
    var valid = true
    result = deadline(m, toPointer(a[2]), now, false, h, wakeAt, valid)
    if not valid: code = EINVAL
    elif not result.failed: result = condWait(t, m, a, wakeAt, h.site, code, act)
  else: result = failure(Unsupported, "C function " & $f)

proc threadCall*(t: var Threads; m: Machine; h: var Host; f: CFn; a: Regs; n: int; now: int64; dest: var Scalar;
                 act: var Action): Failure =
  ## All but the calls that start or end a proc, `eval` does them.
  let p = toPointer(a[0])
  var code = 0
  act = Go
  result = ok()
  case f
  of FnFutex:
    dest = number(0)
    return futex(t, m, h, a, n, now, dest, act)
  of FnUlockWait, FnUlockWake:
    dest = number(0)
    return ulock(t, m, h, f, a, now, dest, act)
  of FnThreadNumber:
    let other = if a[0].bits == 0'u64: t.current else: threadIndex(t, a[0])
    if other < 0: return failure(BadCall, "pthread_threadid_np of a thread that does not exist")
    result = storeScalar(m.mem, toPointer(a[1]), 8, 8, number(int(cGetpid()) + other))
  of FnSchedYield:
    act = Pass
    t.lets = true
  of FnNanosleep: result = sleep(t, m, h, a, now, code, act)
  of FnUsleep, FnSleep: sleepShort(t, m, h, f, a, now, code, act)
  of FnGettid:
    dest = number(int(cGetpid()) + t.current)
    return
  of FnPthreadSelf:
    dest = threadId(t.current)
    return
  of FnPthreadEqual: code = ord(a[0].bits == a[1].bits)
  of FnPthreadJoin: result = join(t, m, a, code, act)
  of FnPthreadDetach: result = detach(t, a[0])
  of FnSchedAffinity:
    var set = number(0)
    result = loadScalar(m.mem, toPointer(a[2]), 8, 8, set)
    if not result.failed and set.init: h.processors = set.bits
  of FnPthreadAffinity, FnAttrDestroy, FnRwAttrDestroy, FnMutexAttrDestroy,
     FnCondAttrInit, FnCondAttrDestroy: discard
  of FnAttrInit:
    result = fillBytes(m.mem, p, AttrSize, 0'u8)
    if not result.failed: result = storeScalar(m.mem, p, 4, 4, number(CreateJoinable))
    if not result.failed: result = storeScalar(m.mem, p + GuardAt, 8, 8, number(PageSize))
    if not result.failed: result = storeScalar(m.mem, p + StackSizeAt, 8, 8, number(ThreadStack))
  of FnAttrGuard: result = storeScalar(m.mem, p + GuardAt, 8, 8, a[1])
  of FnAttrStackSize: result = storeScalar(m.mem, p + StackSizeAt, 8, 8, a[1])
  of FnAttrStack:
    result = storeScalar(m.mem, p + StackAt, 8, 8, a[1])
    if not result.failed: result = storeScalar(m.mem, p + StackSizeAt, 8, 8, a[2])
  of FnAttrGetDetached:
    var state = unset()
    result = loadScalar(m.mem, p, 4, 4, state)
    if not result.failed: result = storeScalar(m.mem, toPointer(a[1]), 4, 4, state)
  of FnAttrGetGuard: result = copyWord(m, p + GuardAt, a[1])
  of FnAttrGetStackSize: result = copyWord(m, p + StackSizeAt, a[1])
  of FnAttrGetStack:
    result = copyWord(m, p + StackAt, a[1])
    if not result.failed: result = copyWord(m, p + StackSizeAt, a[2])
  of FnRwAttrInit: result = fillBytes(m.mem, p, 8, 0'u8)
  of FnRwAttrKind: result = setType(m, a)
  of FnAttrDetached: result = setType(m, a)
  of FnMutexAttrInit: result = fillBytes(m.mem, p, 4, 0'u8)
  of FnMutexAttrType: result = setType(m, a)
  of FnMutexInit, FnMutexDestroy, FnMutexLock, FnMutexTryLock, FnMutexUnlock:
    result = mutexCall(t, m, h, f, a, code, act)
  of FnCondInit, FnCondDestroy, FnCondSignal, FnCondBroadcast, FnCondWait, FnCondTimedWait:
    result = conditionCall(t, m, h, f, a, now, code, act)
  of FnRwLockInit, FnRwLockDestroy, FnRwLockRead, FnRwLockTryRead, FnRwLockWrite, FnRwLockTryWrite, FnRwLockUnlock:
    result = rwLockCall(t, m, f, p, h.site, code, act)
  else: result = failure(Unsupported, "C function " & $f)
  dest = number(code)

# --- the turns for `--all-orders`

const NothingLeft* = -3

proc isFutexWait*(f: CFn; a: Regs): bool =
  f == FnUlockWait or f == FnFutex and int(a[1].bits and 0x7f'u64) in [0, 9]

proc mustBeJoined*(t: Threads; i: int): bool = i != 0 and not t.list[i].detached and not t.list[i].ofLibrary

proc waitPoint(t: Threads; i: int): Point =
  ## What the thread `i`, which has to wait in a call, does when it goes on.
  result = t.orders.points[i]
  case t.list[i].waits
  of OnFutex: result = point(nowhere(), area(wakeOf(t.list[i].address), 1, true), fence = true)
  of OnCond:
    result.role = Acquires       # the mutex
    result.need = FreeMutex
  of OnSleep: result = point(nowhere())
  else: discard

proc mayTakeAgain(m: Machine; p: Point): bool =
  ## The lock is an `RLock`.
  var recursive = number(0)
  result = not loadScalar(m.mem, Pointer(address: p.first.lo + 4'u64, prov: p.prov), 1, 1, recursive).failed and
    recursive.bits == 1'u64

proc hasWhatItNeeds(t: Threads; m: Machine; i: int): bool =
  let p = t.orders.points[i]
  let address = p.first.lo
  result = true
  case p.need
  of FreeLock:
    var state = number(0)
    if not loadScalar(m.mem, Pointer(address: address, prov: p.prov), 4, 4, state).failed and state.bits != 0'u64:
      result = isHeld(t.races.order, i, address) and mayTakeAgain(m, p)
  of FreeMutex:
    let owner = t.mutexes.getOrDefault(address, Mutex(owner: -1, count: 0, kind: 0))
    result = owner.owner < 0 or owner.owner == i and owner.kind != 0
  of NoWriter:
    let writer = t.rwLocks.getOrDefault(address, freeRwLock()).writer
    result = writer < 0 or writer == i
  of NoOwner:
    let x = t.rwLocks.getOrDefault(address, freeRwLock())
    result = x.writer == i or x.writer < 0 and x.readers.len == 0
  of ThreadEnded:
    let other = int(address - EndOf)
    result = other == i or isEnded(t, other) or t.list[other].joined or t.list[other].detached
  else: discard

proc canGoOn(t: Threads; m: Machine; i: int): bool =
  t.orders.where[i] == AtPoint and (t.list[i].waits == Nothing or t.list[i].wakeAt != Never) and
    not isIdle(t.orders, i) and hasWhatItNeeds(t, m, i)

proc goOn(t: var Threads; i: int; steps: int64) =
  ## A thread that sleeps or has a time limit may go on at any moment: the others can be slow. The clock follows.
  if t.list[i].waits == Nothing: return
  t.skipped = max(t.skipped, t.list[i].wakeAt - steps * StepTime)
  wakeUp t.list[i], TimedOut

proc nameWaits(t: var Threads) =
  ## For the report of a deadlock: what the threads that did not get their turn wait for.
  for k in 0 ..< t.living.len:
    let i = t.living[k]
    if t.list[i].waits != Nothing: continue
    if isIdle(t.orders, i):
      t.list[i].waits = InLoop
      continue
    case t.orders.points[i].need
    of FreeLock, FreeMutex: t.list[i].waits = OnMutex
    of NoWriter, NoOwner: t.list[i].waits = OnRwLock
    of ThreadEnded:
      t.list[i].waits = OnThread
      t.list[i].target = int(t.orders.points[i].first.lo - EndOf)
    else: discard

proc stopLibrary*(t: var Threads; me: int) =
  ## The program is over.
  for i in t.living:
    if t.list[i].ofLibrary and i != me:
      hole t.orders, AfterTheEnd
      t.orders.where[i] = Suspended

proc nextInOrder*(t: var Threads; m: Machine; steps: int64): int =
  ## The thread that runs now, -1 when all wait for each other, `NothingLeft` when the program is over.
  let me = t.current
  if t.orders.where[me] == Running:
    if t.list[me].waits == Nothing: return me
    let p = waitPoint(t, me)
    if t.list[me].wakeAt != Never or t.list[me].waits == OnFile: arrive t.orders, me, p
    else:
      t.orders.points[me] = p
      blocked t.orders, me
  settle t.orders
  var files = false
  for i in t.living:
    if t.orders.where[i] == Running: return i      # up to its first point
    files = files or t.list[i].waits == OnFile
  if files: discard checkFiles(t, 0'i32)
  var enabled = 0'u64
  for k in 0 ..< t.living.len:
    let i = t.living[k]
    if canGoOn(t, m, i):
      if isLocal(t.orders.points[i]):
        t.orders.where[i] = Running
        goOn t, i, steps
        return i
      enabled = enabled or (1'u64 shl uint64(i))
  if enabled == 0'u64:
    if t.orders.ended: return NothingLeft
    if files: waitsOutside t.orders
    nameWaits t
    return -1
  result = choose(t.orders, enabled)
  goOn t, result, steps
