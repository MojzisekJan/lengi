# A mutex that was destroyed and set up again with the static initialiser.
{.feature: "assumeSync".}
import std/syncio
type Mutex = object
  abi: array[8, int64]
proc lock(m: ptr Mutex): cint {.importc: "pthread_mutex_lock", header: "<pthread.h>".}
proc unlock(m: ptr Mutex): cint {.importc: "pthread_mutex_unlock", header: "<pthread.h>".}
proc destroy(m: ptr Mutex): cint {.importc: "pthread_mutex_destroy", header: "<pthread.h>".}
var m = default(Mutex)
proc main =
  when defined(macosx): m.abi[0] = 0x32AAABA7   # the static initialiser
  echo lock(addr m), unlock(addr m), destroy(addr m)
  m = default(Mutex)
  when defined(macosx): m.abi[0] = 0x32AAABA7
  echo lock(addr m), unlock(addr m), destroy(addr m)
main()
