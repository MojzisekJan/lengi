# expect: bad-call 14
# A pthread mutex belongs to the thread that locked it.
{.feature: "assumeSync".}
import std/rawthreads

type Mutex = object
  abi: array[8, int64]
proc mutexLock(m: ptr Mutex): cint {.importc: "pthread_mutex_lock".}
proc mutexUnlock(m: ptr Mutex): cint {.importc: "pthread_mutex_unlock".}
var
  mutex: Mutex
  worker: RawThread
proc work(arg: pointer) {.nimcall.} =
  discard mutexUnlock(addr mutex)

proc main {.raises.} =
  when defined(macosx): mutex.abi[0] = 0x32AAABA7   # the static initialiser
  discard mutexLock(addr mutex)
  create worker, work, nil
  join worker

try: main()
except: discard
