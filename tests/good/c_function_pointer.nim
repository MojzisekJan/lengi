# C functions for threads, called through a proc pointer.
import std/syncio

type
  Mutex = object
    abi: array[8, int64]
  LockFn = proc (m: ptr Mutex): cint {.noconv.}

proc lock(m: ptr Mutex): cint {.importc: "pthread_mutex_lock", noconv.}
proc tryLock(m: ptr Mutex): cint {.importc: "pthread_mutex_trylock", noconv.}

proc call(f: LockFn; m: ptr Mutex): cint {.noinline.} = f(m)

proc main =
  var m = default(Mutex)
  when defined(macosx): m.abi[0] = 0x32AAABA7   # the static initialiser
  echo call(lock, addr m)
  echo tryLock(addr m)      # 16, EBUSY
main()
