# Writes a file when it is ready, and then waits for a signal. The first argument says how.
{.feature: "assumeSync".}
import std / [syncio, cmdline, rawthreads]

type Handler = proc (sig: cint) {.cdecl.}
proc signal(sig: cint; handler: nil Handler) {.importc, header: "<signal.h>".}
proc raiseSignal(sig: cint): cint {.importc: "raise", header: "<signal.h>".}

var
  worker: RawThread
  number = 1

proc onSignal(sig: cint) {.cdecl.} =
  echo "signal ", int(sig)
  quit 5

proc spin() {.noinline.} =
  while number != 0: number = number xor 2

proc work(arg: pointer) {.nimcall.} =
  var own = 1
  while own != 0: own = own xor 2

proc main {.raises.} =
  echo "output"
  if paramStr(1) == "handler": signal cint(15), onSignal
  if paramStr(1) == "default":
    signal cint(15), onSignal
    signal cint(15), nil
  if paramStr(1) == "threads": create worker, work, nil
  writeFile "nimcache/stopped.ready", "yes"
  case paramStr(1)
  of "itself": discard raiseSignal(cint(2))
  of "input": echo stdin.readLine()
  of "threads": join worker
  else: spin()
  echo "not reached"

try: main()
except: discard
