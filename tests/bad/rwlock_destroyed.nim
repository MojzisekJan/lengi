# expect: bad-call 21
{.feature: "assumeSync".}
import std/syncio

type RwLock = object
  abi: array[25, int64]

proc init(l: ptr RwLock; attr: nil pointer): cint {.importc: "pthread_rwlock_init".}
proc destroy(l: ptr RwLock): cint {.importc: "pthread_rwlock_destroy".}
proc readLock(l: ptr RwLock): cint {.importc: "pthread_rwlock_rdlock".}
proc unlock(l: ptr RwLock): cint {.importc: "pthread_rwlock_unlock".}

var lock: RwLock
echo init(addr lock, nil)
echo readLock(addr lock)
echo unlock(addr lock)
echo destroy(addr lock)
echo init(addr lock, nil)
echo destroy(addr lock)
# it is not initialised again
echo readLock(addr lock)
