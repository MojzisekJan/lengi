# expect: data-race 13
# strncat reads its source, here three bytes of a text without a zero.
{.feature: "assumeSync".}
import std / rawthreads
proc strncat(to, src: cstring; n: csize_t): cstring {.importc, header: "<string.h>".}
proc usleep(n: cuint): cint {.importc, header: "<unistd.h>".}

var source = ['a', 'b', 'c', 'd']

proc work(arg: pointer) {.nimcall.} =
  var room = default(array[16, char])
  discard usleep(1000)
  discard strncat(cast[cstring](addr room), cast[cstring](addr source), 3)

proc main {.raises.} =
  var a: RawThread
  create a, work, nil
  source[2] = 'x'
  join a

try: main()
except: discard
