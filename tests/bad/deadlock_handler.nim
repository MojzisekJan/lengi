# expect: deadlock 21
# A signal handler cannot release the mutex.
{.feature: "assumeSync".}

type
  Bytes = object
    abi: array[25, int64]

proc mutexInit(m: ptr Bytes; attr: nil ptr Bytes): cint {.importc: "pthread_mutex_init".}
proc mutexLock(m: ptr Bytes): cint {.importc: "pthread_mutex_lock".}
proc signal(sig: cint; handler: proc (s: cint) {.noconv.}): nil pointer {.importc: "signal", header: "<signal.h>".}

var guard: Bytes

proc onSignal(s: cint) {.noconv.} = discard

proc main =
  discard mutexInit(addr guard, nil)
  discard signal(10, onSignal)
  discard mutexLock(addr guard)
  discard mutexLock(addr guard)

main()
