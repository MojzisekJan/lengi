{.feature: "assumeSync".}
# lengi: --many-seeds:20
# Threads that may still run at the end: those of the thread pool, and detached ones.
import std / [threadpool, syncio]
import std / posix / posix

type
  Attr {.importc: "pthread_attr_t", header: "<pthread.h>".} = object
  Start = proc (arg: nil pointer): nil pointer {.cdecl.}

when defined(macosx):
  type ThreadId = nil pointer
else:
  type ThreadId = uint

proc pthread_create(t: var ThreadId; a: nil ptr Attr; start: Start; arg: nil pointer): cint {.importc, header: "<pthread.h>".}
proc pthread_detach(t: ThreadId): cint {.importc, header: "<pthread.h>".}
proc pthread_attr_init(a: nil ptr Attr): cint {.importc, header: "<pthread.h>".}
proc pthread_attr_setdetachstate(a: nil ptr Attr; state: cint): cint {.importc, header: "<pthread.h>".}

proc sleepLong(arg: nil pointer): nil pointer {.cdecl.} =
  var pause = Timespec(tv_sec: Time(100), tv_nsec: clong(0))
  var left = default(Timespec)
  discard nanosleep(pause, left)
  result = nil

initPool 2
var t = default(ThreadId)
if pthread_create(t, nil, sleepLong, nil) == 0: discard pthread_detach(t)
let a = cast[ptr Attr](alloc0(64))
discard pthread_attr_init(a)
discard pthread_attr_setdetachstate(a, when defined(macosx): 2 else: 1)
discard pthread_create(t, a, sleepLong, nil)
echo "end"
