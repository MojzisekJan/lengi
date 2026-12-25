{.feature: "assumeSync".}
# lengi: --many-seeds:20
# `quit` ends the program on purpose, whatever the other thread does.
import std / [rawthreads, os, syncio]
var worker: RawThread

proc work(arg: pointer) {.nimcall.} =
  sleep 100
  echo "not printed"

proc main() {.raises.} =
  create worker, work, nil
  echo "end"
  quit 0

try: main()
except: discard
