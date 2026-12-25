# expect: data-race 14
# strncmp reads three bytes, the last one was changed without an order of the threads.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
proc strncmp(a, b: cstring; n: csize_t): cint {.importc, header: "<string.h>".}
proc usleep(n: cuint): cint {.importc, header: "<unistd.h>".}

var source = ['a', 'b', 'c', 'd']

proc work(arg: pointer) {.nimcall.} =
  var other = ['a', 'b', 'c', 'd']
  discard usleep(1000)
  let same =
    strncmp(cast[cstring](addr other), cast[cstring](addr source), 3) == 0
  echo same

proc main {.raises.} =
  var a: RawThread
  create a, work, nil
  source[2] = 'x'
  join a

try: main()
except: discard
