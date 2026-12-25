# system: macosx
# The wait of the kernel under the locks of the standard library: time limits, wrong values, wake-ups.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

proc ulockWait(op: uint32; p: pointer; value: uint64; limit: uint32): cint {.importc: "__ulock_wait".}
proc ulockWake(op: uint32; p: pointer; value: uint64): cint {.importc: "__ulock_wake".}
proc errnoPlace(): ptr cint {.importc: "__error", header: "<errno.h>".}

const
  Wait = 1'u32
  Wait64 = 5'u32
  All = 0x100'u32
  NoErrno = 0x100_0000'u32

var
  word = 5'u32
  long = 0x1_0000_0005'u64
  go = 0'i32
  workers: array[3, RawThread]
  passed = 0

proc work(arg: pointer) {.nimcall.} =
  while atomicLoadN(addr go, ATOMIC_ACQUIRE) == 0'i32: discard ulockWait(Wait or NoErrno, addr go, 0'u64, 0'u32)
  discard atomicAddFetch(addr passed, 1, ATOMIC_RELAXED)

proc main {.raises.} =
  echo ulockWait(Wait, addr word, 1'u64, 0'u32), " ", ulockWait(Wait or NoErrno, addr word, 1'u64, 0'u32)
  echo ulockWait(Wait, addr word, 5'u64, 1000'u32), " ", errnoPlace()[]
  errnoPlace()[] = 0
  echo ulockWait(Wait or NoErrno, addr word, 5'u64, 1000'u32), " ", errnoPlace()[]
  echo ulockWait(Wait64, addr long, 5'u64, 1000'u32), " ", ulockWait(Wait64 or NoErrno, addr long, long, 1000'u32)
  echo ulockWake(Wait, addr word, 0'u64), " ", errnoPlace()[], " ", ulockWake(Wait or NoErrno, addr word, 0'u64)
  for i in 0 .. 2: create workers[i], work, nil
  atomicStoreN(addr go, 1'i32, ATOMIC_RELEASE)
  discard ulockWake(Wait or All or NoErrno, addr go, 0'u64)
  for i in 0 .. 2: join workers[i]
  echo passed

try: main()
except: echo "no thread"
