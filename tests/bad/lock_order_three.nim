# expect: lock-order 18
# Three threads and three mutexes of the C library: each takes one and the next one.
{.feature: "assumeSync".}
import std / rawthreads
import std / posix / posix

type Mutex {.importc: "pthread_mutex_t", header: "<pthread.h>".} = object
  data: array[8, int]

proc lock(m: ptr Mutex): cint {.importc: "pthread_mutex_lock", header: "<pthread.h>".}
proc unlock(m: ptr Mutex): cint {.importc: "pthread_mutex_unlock", header: "<pthread.h>".}

var mutexes = cast[ptr UncheckedArray[Mutex]](alloc0(3 * 64))

proc work(arg: pointer) {.nimcall.} =
  let i = cast[int](arg)
  let a = cast[ptr Mutex](cast[int](mutexes) + 64 * i)
  let b = cast[ptr Mutex](cast[int](mutexes) + 64 * ((i + 1) mod 3)); discard lock(a); discard lock(b)
  discard unlock(b)
  discard unlock(a)

proc main() {.raises.} =
  let threads = cast[ptr UncheckedArray[RawThread]](alloc0(3 * sizeof(RawThread)))
  when defined(macosx):   # the static initialiser
    for i in 0 ..< 3: cast[ptr UncheckedArray[int]](mutexes)[8 * i] = 0x32AAABA7
  for i in 0 ..< 3: create threads[i], work, cast[pointer](i)
  for i in 0 ..< 3: join threads[i]

try: main()
except: discard
