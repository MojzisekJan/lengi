# Calls of the C library at the edge of what they accept.
import std/syncio
type
  Timespec = array[2, int]
  Tm {.importc: "struct tm", header: "<time.h>".} = object
    tm_gmtoff: int
    tm_zone: cstring
proc clock_gettime(id: cint; t: ptr Timespec): cint {.importc, header: "<time.h>".}
proc localtime_r(t: ptr int; r: ptr Tm): ptr Tm {.importc, header: "<time.h>".}
proc fopen(name, mode: cstring): pointer {.importc, header: "<stdio.h>".}
proc fgets(buf: ptr char; n: cint; f: pointer): nil pointer {.importc, header: "<stdio.h>".}

var t: Timespec = [0, 0]
echo clock_gettime(12345, addr t), " ", clock_gettime(-5, addr t), " ", clock_gettime(1, addr t)
var now = 0
var tm {.noinit.}: Tm
discard localtime_r(addr now, addr tm)
echo tm.tm_zone[0] != '\0'
var buf = ['a', 'b']
let f = fopen("/dev/null", "r")
echo fgets(addr buf[0], 1, f) == nil, " ", ord(buf[0])
echo fgets(addr buf[0], 2, f) == nil
