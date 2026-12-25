{.feature: "assumeSync".}
# lengi: --many-seeds:20
# Different orders that can never hang: one after the other, below a common lock, with tryAcquire, in one thread.
import std / [syncio, rawthreads, locks, atomics]

var a, b, outer: Lock
var ready = 0
var total = 0

proc forwards() =
  withLock a:
    withLock b: inc total

proc backwards() =
  withLock b:
    withLock a: inc total

proc first(arg: pointer) {.nimcall.} = forwards()

proc guarded(arg: pointer) {.nimcall.} =
  withLock outer:
    if arg == nil: forwards() else: backwards()

proc trying(arg: pointer) {.nimcall.} =
  withLock b:
    if tryAcquire(a):
      inc total
      release a

proc sender(arg: pointer) {.nimcall.} =
  forwards()
  atomicStore ready, 1, moRelease

proc receiver(arg: pointer) {.nimcall.} =
  while atomicLoad(ready, moAcquire) == 0: cpuRelax()
  backwards()

proc both(x, y: proc (arg: pointer) {.nimcall.}) {.raises.} =
  var s, t: RawThread
  create s, x, nil
  create t, y, addr total
  join s
  join t

proc main() {.raises.} =
  for lock in [addr a, addr b, addr outer]: initLock lock[]
  forwards()
  backwards()
  var t: RawThread
  create t, first, nil
  join t
  backwards()
  both guarded, guarded
  both first, trying
  both sender, receiver
  withLock b: echo "done"

try: main()
except: quit "no thread"
