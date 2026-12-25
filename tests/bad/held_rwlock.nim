# expect: held-lock 18
# Taken twice for reading and released once.
{.feature: "assumeSync".}
import std/rawthreads

type RwLock = object
  abi: array[25, int64]
proc init(l: ptr RwLock; attr: nil pointer): cint {.importc: "pthread_rwlock_init".}
proc readLock(l: ptr RwLock): cint {.importc: "pthread_rwlock_rdlock".}
proc unlock(l: ptr RwLock): cint {.importc: "pthread_rwlock_unlock".}
var
  lock: RwLock
  worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  discard readLock(addr lock)
  discard unlock(addr lock)
  discard readLock(addr lock)

proc main {.raises.} =
  discard init(addr lock, nil)
  create worker, work, nil
  join worker

try: main()
except: discard
