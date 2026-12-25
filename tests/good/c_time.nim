# The time functions of C with fixed times, and relations between the clocks.
import std/syncio

type
  Tm {.importc: "struct tm", header: "<time.h>".} = object
    tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst: cint
    tm_gmtoff: int
  Timespec = object
    tv_sec, tv_nsec: int

proc gmtime_r(t: ptr int; tm: ptr Tm): nil ptr Tm {.importc, header: "<time.h>".}
proc localtime_r(t: ptr int; tm: ptr Tm): nil ptr Tm {.importc, header: "<time.h>".}
proc time(t: nil ptr int): int {.importc, header: "<time.h>".}
proc clock(): int {.importc, header: "<time.h>".}
proc tzset() {.importc, header: "<time.h>".}
proc setenv(name, value: cstring; overwrite: cint): cint {.importc, header: "<stdlib.h>".}
proc clock_gettime(clock: cint; t: pointer): cint {.importc, header: "<time.h>".}

when defined(macosx):
  const
    Clocks = [0.cint, 4.cint, 5.cint, 6.cint, 8.cint, 9.cint]
    RealClocks = [0.cint]
    ProcessClock = 12.cint
else:
  # 5 is the coarse clock, 11 counts leap seconds too
  const
    Clocks = [0.cint, 1.cint, 4.cint, 5.cint, 7.cint, 11.cint]
    RealClocks = [0.cint, 5.cint, 11.cint]
    ProcessClock = 2.cint

proc show(t: Tm) =
  echo t.tm_year, "-", t.tm_mon, "-", t.tm_mday, " ", t.tm_hour, ":", t.tm_min, ":", t.tm_sec, " ", t.tm_wday, " ", t.tm_yday, " ", t.tm_isdst, " ", t.tm_gmtoff

proc main =
  var tm {.noinit.}: Tm
  for x in [0, 1_000_000_000, 951_827_696, -1]:
    var t = x
    echo gmtime_r(addr t, addr tm) == addr tm
    show tm
  var name = "TZ"
  var zone = "XST-3XDT,M3.5.0,M10.5.0"
  echo setenv(name.toCString, zone.toCString, 1)
  tzset()
  for x in [1_700_000_000, 1_690_000_000]:
    var t = x
    echo localtime_r(addr t, addr tm) == addr tm
    show tm
  var t = 0
  let now = time(addr t)
  echo now == t, " ", now > 1_700_000_000, " ", time(nil) - now in 0 .. 5
  var a = default(Timespec)
  var b = default(Timespec)
  for c in Clocks:
    a.tv_nsec = -1
    b.tv_nsec = -1
    let ok = clock_gettime(c, addr a) == 0 and clock_gettime(c, addr b) == 0
    echo ok, " ", b.tv_sec > a.tv_sec or (b.tv_sec == a.tv_sec and b.tv_nsec >= a.tv_nsec), " ", a.tv_nsec in 0 .. 999_999_999
  for c in RealClocks:
    discard clock_gettime(c, addr a)
    echo a.tv_sec - now in -1 .. 100
  # processor time starts at the start of the process
  discard clock_gettime(ProcessClock, addr a)
  echo a.tv_sec < 100, " ", clock() in 0 .. 100_000_000
  when defined(macosx): echo clock_gettime(1, addr a)   # there is no such clock

main()
