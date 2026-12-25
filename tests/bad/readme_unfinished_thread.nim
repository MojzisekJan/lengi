# expect: unfinished-thread 7
{.feature: "assumeSync".}
import std / [rawthreads, os, syncio]
var worker: RawThread

proc save(arg: pointer) {.nimcall.} =
  sleep 100
  echo "saved"

proc main() {.raises.} =
  create worker, save, nil
  sleep 10

try: main()
except: discard
