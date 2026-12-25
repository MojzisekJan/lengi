# expect: data-race 17
# A read lock lets several threads in, so it must not guard a write.
{.feature: "assumeSync".}
import std/rawthreads

type RwLock = object
  abi: array[25, int64]
proc readLock(l: ptr RwLock): cint {.importc: "pthread_rwlock_rdlock".}
proc unlock(l: ptr RwLock): cint {.importc: "pthread_rwlock_unlock".}
var
  guard: RwLock
  total = 0
  workers: array[2, RawThread]

proc work(arg: pointer) {.nimcall.} =
  discard readLock(addr guard)
  total = total + 1
  discard unlock(addr guard)

proc main {.raises.} =
  when defined(macosx): guard.abi[0] = 0x2DA8B3B4   # the static initialiser
  for i in 0..1: create workers[i], work, nil
  for i in 0..1: join workers[i]

try: main()
except: discard
