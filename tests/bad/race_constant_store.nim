# expect: data-race 6
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
var flag = 0'i32
proc set(arg: pointer) {.nimcall.} =
  flag = 1'i32
proc main {.raises.} =
  var a, b: RawThread
  create a, set, nil
  create b, set, nil
  join a
  join b
  echo flag
try: main()
except: echo "no thread"
