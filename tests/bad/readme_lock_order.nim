# expect: lock-order 15
{.feature: "assumeSync".}
import std / [rawthreads, locks, os]
var account, log: Lock
var worker: RawThread

proc audit(arg: pointer) {.nimcall.} =
  acquire log
  acquire account
  release account
  release log

proc pay() =
  acquire account
  acquire log
  release log
  release account

proc main() {.raises.} =
  create worker, audit, nil
  sleep 10
  pay()
  join worker

try: main()
except: discard
