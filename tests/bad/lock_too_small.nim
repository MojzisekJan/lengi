# expect: out-of-bounds 7
# The block is smaller than a mutex.
import std / syncio
proc mutexLock(m: nil pointer): cint {.importc: "pthread_mutex_lock".}

let p = alloc0(8)
echo mutexLock(p)
dealloc p
