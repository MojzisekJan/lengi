# expect: leak 9
# Two threads end with a string in a thread variable.
{.feature: "assumeSync".}
import std/[syncio, rawthreads]

var line {.threadvar.}: string

proc work(arg: pointer) {.nimcall.} =
  line = "a string that is too long for the short form, number " & $cast[ptr int](arg)[]

proc main() {.raises.} =
  var number = 5
  var t: RawThread
  for i in 0..1:
    create t, work, addr number
    join t
  echo "done"

try: main()
except: echo "failed"
