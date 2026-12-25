# Sleeping takes no processor time.
import std/syncio
import std/posix/posix

proc ticks(): clong {.importc: "clock", header: "<time.h>".}
proc cpuNs(id: cint): int =
  var t = Timespec()
  if clock_gettime(id, t) != 0: return -1
  result = int(t.tv_sec) * 1000000000 + int(t.tv_nsec)

var ts = Timespec(tv_sec: Time(0), tv_nsec: clong(100000000))
var rem = Timespec()
let c = ticks()
let p = cpuNs(2)
let t = cpuNs(3)
let r = nanosleep(ts, rem)
let dc = ticks() - c
let dp = cpuNs(2) - p
let dt = cpuNs(3) - t
echo r, " ", dc < 50000, " ", dp < 50000000, " ", dt < 50000000
