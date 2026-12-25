# A read-write lock that was destroyed and set up again, by `init` and with the static initialiser.
{.feature: "assumeSync".}
import std/syncio

type RwLock = object
  abi: array[25, int64]

proc init(l: ptr RwLock; attr: nil pointer): cint {.importc: "pthread_rwlock_init".}
proc destroy(l: ptr RwLock): cint {.importc: "pthread_rwlock_destroy".}
proc readLock(l: ptr RwLock): cint {.importc: "pthread_rwlock_rdlock".}
proc writeLock(l: ptr RwLock): cint {.importc: "pthread_rwlock_wrlock".}
proc unlock(l: ptr RwLock): cint {.importc: "pthread_rwlock_unlock".}

var l = default(RwLock)
proc main =
  for _ in 1..2:
    echo init(addr l, nil), readLock(addr l), readLock(addr l), unlock(addr l), unlock(addr l), destroy(addr l)
  l = default(RwLock)
  when defined(macosx): l.abi[0] = 0x2DA8B3B4   # the static initialiser
  echo writeLock(addr l), unlock(addr l), destroy(addr l)
main()
