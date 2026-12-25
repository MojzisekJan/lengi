# The static initialiser of a recursive mutex.
{.feature: "assumeSync".}
import std/syncio
type Mutex = object
  abi: array[8, int64]
proc lock(m: ptr Mutex): cint {.importc: "pthread_mutex_lock".}
proc unlock(m: ptr Mutex): cint {.importc: "pthread_mutex_unlock".}
var m, checked: Mutex
proc main =
  when defined(macosx):
    m.abi[0] = 0x32AAABA2
    checked.abi[0] = 0x32AAABA1
  else:
    m.abi[2] = 1
    checked.abi[2] = 2
  echo lock(addr m), lock(addr m), unlock(addr m), unlock(addr m), " ", unlock(addr m)
  echo lock(addr checked), " ", lock(addr checked), " ", unlock(addr checked), " ", unlock(addr checked)
main()
