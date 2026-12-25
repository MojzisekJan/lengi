# expect: lock-order 43
# Two threads can read at the same time, so the read-write lock does not help against the different orders.
{.feature: "assumeSync".}
import std/syncio

type
  Bytes = object
    abi: array[25, int64]

proc threadCreate(t: ptr uint; attr: nil pointer; fn: proc (x: pointer): pointer {.noconv.}; arg: nil pointer): cint {.
  importc: "pthread_create".}
proc threadJoin(t: uint; res: nil ptr pointer): cint {.importc: "pthread_join".}
proc mutexInit(m: ptr Bytes; attr: nil ptr Bytes): cint {.importc: "pthread_mutex_init".}
proc mutexLock(m: ptr Bytes): cint {.importc: "pthread_mutex_lock".}
proc mutexUnlock(m: ptr Bytes): cint {.importc: "pthread_mutex_unlock".}
proc lockInit(l: ptr Bytes; attr: nil ptr Bytes): cint {.importc: "pthread_rwlock_init".}
proc readLock(l: ptr Bytes): cint {.importc: "pthread_rwlock_rdlock".}
proc writeLock(l: ptr Bytes): cint {.importc: "pthread_rwlock_wrlock".}
proc unlockRw(l: ptr Bytes): cint {.importc: "pthread_rwlock_unlock".}
proc usleep(us: cuint): cint {.importc: "usleep".}

var
  a, b, guard: Bytes
  id = 0'u

proc first(arg: pointer): pointer {.noconv.} =
  discard readLock(addr guard)
  discard mutexLock(addr a)
  discard mutexLock(addr b)
  discard mutexUnlock(addr b)
  discard mutexUnlock(addr a)
  discard unlockRw(addr guard)
  result = cast[pointer](1)

proc main =
  discard mutexInit(addr a, nil)
  discard mutexInit(addr b, nil)
  discard lockInit(addr guard, nil)
  discard threadCreate(addr id, nil, first, cast[pointer](1))
  discard usleep(1000)
  discard readLock(addr guard)
  discard mutexLock(addr b)
  discard mutexLock(addr a)
  discard mutexUnlock(addr a)
  discard mutexUnlock(addr b)
  discard unlockRw(addr guard)
  discard threadJoin(id, nil)
  echo "done"

main()
