# expect: data-race 9
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
var hits = 0
var workers: array[2, RawThread]

proc count(arg: pointer) {.nimcall.} =
  for i in 1..10:
    hits = hits + 1

proc main() {.raises.} =
  for i in 0..1: create workers[i], count, nil
  for i in 0..1: join workers[i]
  echo hits

try: main()
except: discard
