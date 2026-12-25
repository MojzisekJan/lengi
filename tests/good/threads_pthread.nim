# The locks of pthread, called directly.
{.feature: "assumeSync".}
import std/syncio

type
  Bytes = object
    abi: array[25, int64]

proc threadCreate(t: ptr uint; attr: nil pointer; fn: proc (x: pointer): pointer {.noconv.}; arg: nil pointer): cint {.
  importc: "pthread_create".}
proc threadJoin(t: uint; res: ptr pointer): cint {.importc: "pthread_join".}
proc mutexInit(m: ptr Bytes; attr: nil ptr Bytes): cint {.importc: "pthread_mutex_init".}
proc mutexLock(m: ptr Bytes): cint {.importc: "pthread_mutex_lock".}
proc mutexTryLock(m: ptr Bytes): cint {.importc: "pthread_mutex_trylock".}
proc mutexUnlock(m: ptr Bytes): cint {.importc: "pthread_mutex_unlock".}
proc mutexDestroy(m: ptr Bytes): cint {.importc: "pthread_mutex_destroy".}
proc attrInit(a: ptr Bytes): cint {.importc: "pthread_mutexattr_init".}
proc attrType(a: ptr Bytes; kind: cint): cint {.importc: "pthread_mutexattr_settype".}
proc condWait(c, m: ptr Bytes): cint {.importc: "pthread_cond_wait".}
proc condSignal(c: ptr Bytes): cint {.importc: "pthread_cond_signal".}
proc readLock(l: ptr Bytes): cint {.importc: "pthread_rwlock_rdlock".}
proc writeLock(l: ptr Bytes): cint {.importc: "pthread_rwlock_wrlock".}
proc tryWriteLock(l: ptr Bytes): cint {.importc: "pthread_rwlock_trywrlock".}
proc unlockRw(l: ptr Bytes): cint {.importc: "pthread_rwlock_unlock".}
proc rwInit(l: ptr Bytes; attr: nil ptr Bytes): cint {.importc: "pthread_rwlock_init".}
proc condInit(c: ptr Bytes; attr: nil ptr Bytes): cint {.importc: "pthread_cond_init".}
proc threadExit(res: pointer) {.importc: "pthread_exit".}
proc once(o: ptr Bytes; fn: proc () {.noconv.}): cint {.importc: "pthread_once".}

var
  mutex, cond, rw, attr, nested, started: Bytes
  ready = false
  shared = 0
  setups = 0

proc setup {.noconv.} = setups = setups + 1

proc work(arg: pointer): pointer {.noconv.} =
  discard once(addr started, setup)
  for i in 1..30:
    discard writeLock(addr rw)
    shared = shared + 1
    discard unlockRw(addr rw)
    discard readLock(addr rw)
    if shared < i: echo "too small"
    discard unlockRw(addr rw)
  discard mutexLock(addr mutex)
  ready = true
  discard condSignal(addr cond)
  discard mutexUnlock(addr mutex)
  result = cast[pointer](cast[int](arg) * 2)

proc deeper(n: int) =
  var numbers: array[4, int] = [n, n, n, n]
  if n == 0: threadExit cast[pointer](44)
  deeper numbers[3] - 1

proc leaves(arg: pointer): pointer {.noconv.} =
  deeper 5
  result = cast[pointer](1)

proc main =
  when defined(macosx):   # zeros are no valid initial value there
    echo mutexInit(addr mutex, nil), condInit(addr cond, nil), rwInit(addr rw, nil)
  var ids: array[2, uint] = [0'u, 0'u]
  for i in 0..1: echo threadCreate(addr ids[i], nil, work, cast[pointer](i + 21))
  discard mutexLock(addr mutex)
  while not ready: discard condWait(addr cond, addr mutex)
  discard mutexUnlock(addr mutex)
  for i in 0..1:
    var res = cast[pointer](1)
    echo threadJoin(ids[i], addr res), " ", cast[int](res)
  var id = 0'u
  var left = cast[pointer](1)
  echo threadCreate(addr id, nil, leaves, cast[pointer](1)), threadJoin(id, addr left), " ", cast[int](left)
  echo shared, " ", setups
  discard once(addr started, setup)
  echo setups
  discard attrInit(addr attr)
  discard attrType(addr attr, (when defined(macosx): 2 else: 1))
  echo mutexInit(addr nested, addr attr)
  echo mutexLock(addr nested), mutexLock(addr nested), mutexTryLock(addr nested)
  for i in 1..3: echo mutexUnlock(addr nested)
  echo mutexDestroy(addr nested)
  echo mutexLock(addr mutex), " ", mutexTryLock(addr mutex), " ", mutexUnlock(addr mutex)
  echo readLock(addr rw), " ", tryWriteLock(addr rw), " ", unlockRw(addr rw)

main()
