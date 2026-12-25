# expect: data-race 9
{.feature: "assumeSync".}
import std / rawthreads
proc strcpy(to, src: cstring): cstring {.importc, header: "<string.h>".}

var text: array[16, char]

proc work(arg: pointer) {.nimcall.} =
  discard strcpy(cast[cstring](addr text), cstring"a text")

proc main {.raises.} =
  var a, b: RawThread
  create a, work, nil
  create b, work, nil
  join a
  join b

try: main()
except: discard
