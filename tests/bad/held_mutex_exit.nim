# expect: held-lock 15
# `pthread_exit` leaves the thread two procs below, a mutex of the C library is still locked.
{.feature: "assumeSync".}
import std/rawthreads

type Mutex = object
  abi: array[8, int64]
proc mutexLock(m: ptr Mutex): cint {.importc: "pthread_mutex_lock".}
proc threadExit(res: nil pointer) {.importc: "pthread_exit".}
var
  mutex: Mutex
  worker: RawThread

proc leaveNow() {.noinline.} =
  threadExit nil

proc work(arg: pointer) {.nimcall.} =
  discard mutexLock(addr mutex)
  leaveNow()

proc main {.raises.} =
  when defined(macosx): mutex.abi[0] = 0x32AAABA7   # the static initialiser
  create worker, work, nil
  join worker

try: main()
except: discard
