# expect: data-race 27
# The worker has unlocked the mutex, but nothing says so to the thread that destroys it.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

type Mutex = object
  abi: array[8, int64]
proc mutexInit(m: ptr Mutex; attr: nil pointer): cint {.importc: "pthread_mutex_init".}
proc mutexDestroy(m: ptr Mutex): cint {.importc: "pthread_mutex_destroy".}
proc mutexLock(m: ptr Mutex): cint {.importc: "pthread_mutex_lock".}
proc mutexUnlock(m: ptr Mutex): cint {.importc: "pthread_mutex_unlock".}

var
  guard: Mutex
  ready = 0
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  discard mutexLock(addr guard)
  discard mutexUnlock(addr guard)
  atomicStore ready, 1, moRelaxed

proc main {.raises.} =
  discard mutexInit(addr guard, nil)
  create worker, work, nil
  while atomicLoad(ready, moRelaxed) == 0: cpuRelax()
  discard mutexDestroy(addr guard)
  join worker

try: main()
except: discard
