# Ends with a failed check. The first argument says which.
{.feature: "assumeSync".}
import std / [syncio, cmdline, assertions, rawthreads]
proc fromSeq(i: int): int =
  let items = @[1, 2, 3]
  items[i]

proc fromArray(i: int): int {.noinline.} =
  let items = [1, 2, 3]
  items[i]

proc half(n: int): int {.noinline.} = 12 div n

var worker: RawThread
proc work(arg: pointer) {.nimcall.} = assert fromSeq(0) == 2

proc main {.raises.} =
  case paramStr(1)
  of "seq": echo fromSeq(5)
  of "array": echo fromArray(paramCount() + 4)
  of "div": echo half(paramCount() - 1)
  of "do": doAssert fromSeq(0) == 2, "first"
  of "thread":
    create worker, work, nil
    join worker
  else: quit 1

try: main()
except: discard
