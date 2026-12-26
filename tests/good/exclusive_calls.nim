# lengi: --exclusive
import std / [syncio, rawthreads, locks]

# A thread enters a proc with a `var` parameter while the proc that started it still runs. Then it makes so many calls
# with such parameters that lengi uses the ids of the first ones again.

{.feature: "assumeSync".}

type
  Pool = object
    n, steps: int

var
  lock: Lock
  entered = false
  left = false
  pool = Pool(n: 0, steps: 0)
  thread = default(RawThread)

proc step(n: var int) {.noinline.} = n = n + 1

proc isSet(flag: var bool): bool =
  acquire lock
  result = flag
  release lock

proc set(flag: var bool) =
  acquire lock
  flag = true
  release lock

proc loop(p: var Pool) {.noinline.} =
  set entered
  while not isSet(left): discard
  for i in 1 .. 20000: step p.n

proc worker(arg: pointer) {.nimcall.} = loop cast[ptr Pool](arg)[]

proc start(p: var Pool) {.noinline.} =
  try: create thread, worker, addr p
  except: quit 1
  while not isSet(entered): discard

# A pointer that a call has kept is not one of the parameter of a later call, even if there were many calls between.

type
  Counter = object
    n: int

var kept: nil ptr Counter = nil

proc keep(c: var Counter) {.noinline.} = kept = addr c

proc useOnce(c: var Counter; other: ptr Counter) {.noinline.} =
  echo c.n
  other.n = 10
  let p = kept
  if p != nil: p.n = p.n + 1

proc main() =
  initLock lock
  start pool
  set left
  join thread
  echo pool.n

  var c = Counter(n: 0)
  let other = addr c
  keep c
  for i in 1 .. 8192: step pool.steps
  useOnce c, other
  echo c.n

main()
