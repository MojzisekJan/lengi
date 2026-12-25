# system: linux
# Waiting with a time limit, and times that the kernel does not accept.
{.feature: "assumeSync".}
import std/syncio
import std/posix/posix

proc syscall(n: clong): clong {.importc, varargs, header: "<unistd.h>".}
proc errnoPtr(): ptr cint {.importc: "__errno_location", header: "<errno.h>".}

var value = 0'i32
var limit: array[2, int64] = [0'i64, 1_000_000'i64]

proc wait(expected: int32): clong =
  errnoPtr()[] = 0
  result = syscall(202, addr value, 0'i32, expected, addr limit[0], nil, 0'i32)

proc nap(ns: int): cint =
  var ts = Timespec(tv_sec: Time(0), tv_nsec: clong(ns))
  var rest = Timespec()
  errnoPtr()[] = 0
  result = nanosleep(ts, rest)

echo wait(0'i32), " ", errnoPtr()[]
echo wait(1'i32), " ", errnoPtr()[]
limit[1] = 1_000_000_000'i64
echo wait(0'i32), " ", errnoPtr()[]
limit = [-1'i64, 0'i64]
echo wait(0'i32), " ", errnoPtr()[]
echo nap(999_999), " ", errnoPtr()[]
echo nap(1_000_000_000), " ", errnoPtr()[]
echo nap(-1), " ", errnoPtr()[]
