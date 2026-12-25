# The calendar and the clocks of time.h.
import std/syncio

type
  Calendar = object
    sec, min, hour, mday, mon, year, wday, yday, isdst: cint
    offset: int
    zone: nil pointer
proc mktime(t: ptr Calendar): int {.importc: "mktime".}
proc timegm(t: ptr Calendar): int {.importc: "timegm".}
proc gmtime(t: ptr int): nil ptr Calendar {.importc: "gmtime".}
proc localtime(t: ptr int): nil ptr Calendar {.importc: "localtime".}
proc strftime(to: pointer; n: csize_t; format: cstring; t: ptr Calendar): csize_t {.importc: "strftime".}
proc time(t: nil ptr int): int {.importc: "time".}
proc gettimeofday(t: pointer; zone: nil pointer): cint {.importc: "gettimeofday".}
proc timespec_get(t: pointer; base: cint): cint {.importc: "timespec_get".}
proc clock_getres(clock: cint; t: pointer): cint {.importc: "clock_getres".}
proc setenv(name, value: cstring; overwrite: cint): cint {.importc, header: "<stdlib.h>".}
proc tzset() {.importc: "tzset".}

proc show(t: ptr Calendar): string =
  var room = default(array[64, char])
  if strftime(addr room, 64, cstring"%Y-%m-%d %H:%M:%S %a %j", t) == 0: return "too long"
  result = $cast[cstring](addr room)

proc main =
  echo setenv(cstring"TZ", cstring"UTC-2", 1)
  tzset()
  var seconds = 1_000_000_000
  let there = gmtime(addr seconds)
  if there != nil:
    echo show(there), " ", timegm(there)
  let here = localtime(addr seconds)
  if here != nil:
    echo show(here), " ", mktime(here)

  var t {.noinit.}: Calendar   # the days of the week and of the year are not read
  t.sec = 75
  t.min = 59
  t.hour = 23
  t.mday = 31
  t.mon = 11
  t.year = 99
  t.isdst = 0
  echo timegm(addr t), " ", t.sec, " ", t.mday, " ", t.mon, " ", t.year, " ", t.wday, " ", t.yday
  var room = default(array[4, char])
  echo strftime(addr room, 4, cstring"%Y", addr t)

  let now = time(nil)
  var parts = [0, 0]
  echo gettimeofday(addr parts, nil), " ", parts[0] - now in 0 .. 1
  echo timespec_get(addr parts, 1), " ", parts[0] - now in 0 .. 1, " ", timespec_get(addr parts, 77)
  echo clock_getres(0, addr parts), " ", parts[0], " ", parts[1] in 1 .. 1_000_000

main()
