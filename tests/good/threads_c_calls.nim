# C functions in two threads: they read no further than needed, and texts of the C library are no memory of the program.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
proc strerror(code: cint): cstring {.importc, header: "<string.h>".}
proc strncmp(a, b: cstring; n: csize_t): cint {.importc, header: "<string.h>".}
proc strcmp(a, b: cstring): cint {.importc, header: "<string.h>".}
proc strchr(s: cstring; c: cint): nil cstring {.importc, header: "<string.h>".}
proc atoi(s: cstring): cint {.importc, header: "<stdlib.h>".}
proc getenv(name: cstring): nil cstring {.importc, header: "<stdlib.h>".}

var text = ['1', '2', ',', 'a', 'b', 'c', '\0']   # the other thread writes behind the comma
var sums: array[2, int]

proc work(arg: pointer) {.nimcall.} =
  let s = cast[cstring](addr text)
  for i in 1 .. 50:
    sums[1] += int(atoi(s)) + int(strncmp(s, cstring"12,", 3)) + ord(strcmp(s, cstring"12;") < 0)
    sums[1] += ord(strchr(s, cint(',')) != nil) + ord(strerror(2) == cstring"") + ord(getenv(cstring"LENGI_NO") == nil)

proc main {.raises.} =
  var a: RawThread
  create a, work, nil
  for i in 1 .. 50:
    text[3] = char(ord('a') + i mod 20)
    text[4] = 'x'
    sums[0] += ord(strerror(2) == cstring"") + ord(getenv(cstring"LENGI_NO") == nil)
  join a
  echo sums[0], " ", sums[1]

try: main()
except: discard
