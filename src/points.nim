## Which operations are points for `--all-orders`, and what they touch. See orders.nim.

import "../compiler/src/lib" / intrinsics
import values, code, cnames, orders, threads, races

type
  Effect* = enum
    Own,          ## no other thread notices the call
    Shared,       ## it has a `Point`
    Refused       ## not supported while all orders are tried

proc isPrinted(f: CFn; a: Regs): bool =
  ## Output, which is the same in every run.
  f in {FnPrintf, FnVprintf, FnPuts, FnPutchar, FnFflush, FnSetvbuf, FnAtexit} or
    f in {FnWrite, FnWritev, FnDprintf} and a[0].bits in 1'u64 .. 2'u64

proc isThreadCall(f: CFn): bool = f >= FnPthreadCreate and f <= FnNanosleep

proc hasHiddenState(f: CFn): bool =
  ## Shared by the threads, but the same in every run.
  f in {FnExit, FnExitNow, FnAbort, FnRand, FnSrand, FnRandom, FnSrandom, FnSetenv, FnUnsetenv, FnGetenv, FnStrtok, FnStrerror, FnLocaltime,
        FnGmtime}

proc effectOf*(o: var Orders; f: CFn; a: Regs): Effect =
  ## Notes what the result of the search does not cover.
  case f
  of FnMemcpy .. FnStrlen, FnSprintf, FnSnprintf, FnVsprintf, FnVsnprintf, FnPopcount .. FnMiSize, FnErrno,
     FnWide .. FnAffinity,
     FnMiCollect, FnMiOption, FnMiStatsMerge, FnMiStatsGet, FnClockGetres, FnTzset .. FnGmtimeR, FnMktime .. FnStrftime,
     FnEnviron, FnProgramName, FnExecutablePath, FnMachTimebase, FnSysctl, FnIsatty, FnSyscall, FnGetpagesize, FnRandR,
     FnMemalign, FnAlignedAlloc, FnStrcmp .. FnStrnlen, FnStrtokR .. FnStrndup, FnAtoi .. FnToupper, FnHtons .. FnInetAddr, FnUname,
     FnSin .. FnFmaf: result = Own
  of FnMmap:
    result = if (a[3].bits and 0x1020'u64) != 0'u64: Own else: Shared
    if result == Shared: hole o, UsesFiles
  of FnMunmap, FnMsync: result = Own
  of FnClockGettime, FnTimespecGet .. FnClock, FnMachTime:
    hole o, UsesClock
    result = Own
  of FnGetrandom, FnGetentropy:
    hole o, UsesRandom
    result = Own
  of FnPthreadExit, FnStackWord .. FnLongjmp, FnPthreadSelf, FnPthreadEqual, FnPthreadAffinity .. FnMutexAttrType, FnCondAttrInit,
     FnCondAttrDestroy, FnThreadNumber, FnGettid, FnSchedYield .. FnNanosleep: result = Own
  of FnFork .. FnAlarm: result = Refused
  else:
    result = Shared
    if not isThreadCall(f) and not hasHiddenState(f) and not isPrinted(f, a): hole o, UsesFiles

proc isRepeatable*(f: CFn; a: Regs): bool =
  ## A loop that waits may do this again and again without a change, see `Loop`.
  f in {FnSchedYield .. FnNanosleep, FnErrno, FnPthreadSelf, FnGettid} or isFutexWait(f, a)

proc pointOf*(t: Threads; f: CFn; a: Regs): Point =
  ## Of a C function that is `Shared`.
  let p = a[0].bits
  let mine = area(p, 1, true)
  result = point(area(TheOutside, 1, true))
  case f
  of FnFutex:
    let queue = area(wakeOf(p), 1, true)
    result = if isFutexWait(f, a): point(area(p, 4, false), queue, fence = true)
             else: point(nowhere(), queue, fence = true)
  of FnUlockWait, FnUlockWake:
    let queue = area(wakeOf(a[1].bits), 1, true)
    result = if isFutexWait(f, a): point(area(a[1].bits, 8, false), queue, fence = true)
             else: point(nowhere(), queue, fence = true)
  of FnMutexLock: result = point(mine, role = Acquires, need = FreeMutex)
  of FnMutexUnlock, FnRwLockUnlock: result = point(mine, role = Releases)
  of FnRwLockRead: result = point(mine, role = Acquires, need = NoWriter)
  of FnRwLockWrite: result = point(mine, role = Acquires, need = NoOwner)
  of FnMutexInit, FnMutexDestroy, FnMutexTryLock, FnRwLockInit, FnRwLockDestroy, FnRwLockTryRead, FnRwLockTryWrite,
     FnCondInit, FnCondDestroy, FnCondSignal, FnCondBroadcast, FnPthreadOnce: result = point(mine)
  of FnCondWait, FnCondTimedWait: result = point(area(a[1].bits, 1, true), mine, role = Releases)
  of FnPthreadCreate: result = point(area(Creation, 1, true))
  of FnPthreadJoin:
    let other = threadIndex(t, a[0])
    result = if other < 0: point(nowhere())
             else: point(area(EndOf + uint64(other), 1, true), role = Acquires, need = ThreadEnded)
  of FnPthreadDetach:
    let other = threadIndex(t, a[0])
    result = if other < 0: point(nowhere())
             else: point(area(EndOf + uint64(other), 1, true), area(Unfinished + uint64(other), 1, true))
  of FnExit, FnExitNow, FnAbort: result = point(area(TheEnd, 1, true))
  else: discard

proc pointOf*(op: IntrinsicOp; a: Regs; size: int; p: Pointer): Point =
  ## Of an atomic operation at `p`. The memory order is an argument of the GCC function.
  template isStrong(i: int): bool {.untyped.} = int(a[i].bits and 0xff'u64) == SeqCst
  case op
  of AtomicThreadFenceOp: result = point(nowhere(), fence = isStrong(0))
  of AtomicLoadOp: result = point(area(p.address, size, false), strong = isStrong(1))
  of AtomicClearOp, AtomicTestAndSetOp: result = point(area(p.address, 1, true), strong = isStrong(1))
  of AtomicCompareExchangeOp: result = point(area(p.address, size, true), strong = isStrong(4) or isStrong(5))
  else: result = point(area(p.address, size, true), strong = isStrong(2))

proc lockPoint*(event: LockEvent; p: Pointer; isOwner: bool): Point =
  ## A `Lock` of the standard library: getting it and giving it back are one step each. While a thread that has the
  ## lock can release it nobody else can get it. A release by another thread may also come first, when the lock is free.
  let whole = area(p.address, 4, true)
  if event == LockWanted: point(whole, role = Acquires, need = FreeLock, prov = p.prov)
  else: point(whole, role = if isOwner: Releases else: Touches)

proc endPoint*(t: Threads; me: int): Point =
  ## Of the running thread. The end of the program looks whether the threads that it should join have ended.
  point(area(EndOf + uint64(me), 1, true),
        (if mustBeJoined(t, me): area(Unfinished + uint64(me), 1, true) else: nowhere()), role = Releases)

proc lastPoint*(): Point = point(area(Unfinished, 64, false), area(TheEnd, 1, true))
  ## The main thread returns.
