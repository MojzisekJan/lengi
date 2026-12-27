# expect: lost-update 23
# lengi: --lost-updates
# An item of an array in an object, and a proc that computes.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

type Account = object
  balance: int
  notes: array[4, int]

var
  gate: Lock
  account = Account()

proc twice(x: int): int = (if x > 1000: x - 1000 else: x) * 2

proc field(k: int) =
  acquire gate
  let old = account.notes[k and 3]
  release gate
  let next = twice(old) + 1
  acquire gate
  account.notes[k and 3] = next
  release gate

proc work(arg: pointer) {.nimcall.} =
  for k in 1..30: field(k)

proc main() {.raises.} =
  initLock gate
  var a, b: RawThread
  create a, work, nil
  create b, work, nil
  join a
  join b

try: main()
except: echo "no thread"
