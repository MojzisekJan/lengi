# A condition variable may be destroyed when all waiting threads were woken. They still need the mutex.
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
proc condInit(c: ptr Bytes; attr: nil ptr Bytes): cint {.importc: "pthread_cond_init".}
proc condWait(c, m: ptr Bytes): cint {.importc: "pthread_cond_wait".}
proc condBroadcast(c: ptr Bytes): cint {.importc: "pthread_cond_broadcast".}
proc condDestroy(c: ptr Bytes): cint {.importc: "pthread_cond_destroy".}
proc usleep(us: cuint): cint {.importc: "usleep".}

var
  mutex, cond: Bytes
  ready = false
  id = 0'u

proc waiter(arg: pointer): pointer {.noconv.} =
  discard mutexLock(addr mutex)
  while not ready: discard condWait(addr cond, addr mutex)
  discard mutexUnlock(addr mutex)
  result = cast[pointer](1)

proc main =
  discard mutexInit(addr mutex, nil)
  discard condInit(addr cond, nil)
  discard threadCreate(addr id, nil, waiter, cast[pointer](1))
  discard usleep(1000)
  discard mutexLock(addr mutex)
  ready = true
  discard condBroadcast(addr cond)
  discard mutexUnlock(addr mutex)
  echo condDestroy(addr cond)
  discard threadJoin(id, nil)
  echo "done"

main()
