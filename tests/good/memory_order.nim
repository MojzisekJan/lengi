# The usual small programs for memory models, each runs many times. No outcome that C forbids may come up, and nor may
# load buffering, which C allows. The outcomes that have to come up are in tests/bad/weak_*.nim.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

type
  Orders = object
    store, load: MemoryOrder
    fence: bool            ## a sequentially consistent one between the two operations of a thread
  Test = object
    name: string
    threads: array[4, proc (arg: pointer) {.nimcall.}]
    count: int
    isStrange: proc (): bool {.nimcall.}
    orders: Orders

const Rounds = 200

var
  x, y, r0, r1, r2, r3: int
  orders: Orders

proc maybeFence() =
  if orders.fence: atomicFence moSequentiallyConsistent

proc storeXLoadY(arg: pointer) {.nimcall.} =
  atomicStore x, 1, orders.store
  maybeFence()
  r0 = atomicLoad(y, orders.load)

proc storeYLoadX(arg: pointer) {.nimcall.} =
  atomicStore y, 1, orders.store
  maybeFence()
  r1 = atomicLoad(x, orders.load)

proc loadYStoreX(arg: pointer) {.nimcall.} =
  r0 = atomicLoad(y, orders.load)
  atomicStore x, 1, orders.store

proc loadXStoreY(arg: pointer) {.nimcall.} =
  r1 = atomicLoad(x, orders.load)
  atomicStore y, 1, orders.store

proc storeBoth(arg: pointer) {.nimcall.} =
  atomicStore x, 1, moRelaxed
  maybeFence()
  atomicStore y, 1, orders.store

proc storeX(arg: pointer) {.nimcall.} = atomicStore x, 1, orders.store
proc storeY(arg: pointer) {.nimcall.} = atomicStore y, 1, orders.store

proc loadYThenX(arg: pointer) {.nimcall.} =
  r0 = atomicLoad(y, orders.load)
  maybeFence()
  r1 = atomicLoad(x, orders.load)

proc loadXThenY(arg: pointer) {.nimcall.} =
  r2 = atomicLoad(x, orders.load)
  maybeFence()
  r3 = atomicLoad(y, orders.load)

proc countX(arg: pointer) {.nimcall.} =
  for i in 1..3: atomicStore x, i, orders.store

proc loadXTwice(arg: pointer) {.nimcall.} =
  r0 = atomicLoad(x, orders.load)
  r1 = atomicLoad(x, orders.load)

proc increment(arg: pointer) {.nimcall.} =
  var old = atomicLoad(x, moRelaxed)
  while not atomicCompareExchangeWeak(x, old, old + 1, moRelaxed): discard

proc nothing(arg: pointer) {.nimcall.} = discard

proc bothZero(): bool {.nimcall.} = r0 == 0 and r1 == 0
proc bothOne(): bool {.nimcall.} = r0 == 1 and r1 == 1
proc newThenOld(): bool {.nimcall.} = r0 == 1 and r1 == 0
proc backwards(): bool {.nimcall.} = r1 < r0
proc disagree(): bool {.nimcall.} = r0 == 1 and r1 == 0 and r2 == 1 and r3 == 0
proc lost(): bool {.nimcall.} = x != 3

proc run(t: Test): int {.raises.} =
  result = 0
  orders = t.orders
  for _ in 0..<Rounds:
    x = 0; y = 0; r0 = 0; r1 = 0; r2 = 0; r3 = 0
    var threads {.noinit.}: array[4, RawThread]
    for i in 0..<t.count: create threads[i], t.threads[i], nil
    for i in 0..<t.count: join threads[i]
    if t.isStrange(): inc result

proc main {.raises.} =
  let relaxed = Orders(store: moRelaxed, load: moRelaxed, fence: false)
  let paired = Orders(store: moRelease, load: moAcquire, fence: false)
  let strict = Orders(store: moSequentiallyConsistent, load: moSequentiallyConsistent, fence: false)
  let fenced = Orders(store: moRelaxed, load: moRelaxed, fence: true)
  let buffering = [storeXLoadY, storeYLoadX, nothing, nothing]
  let passing = [storeBoth, loadYThenX, nothing, nothing]
  let early = [loadYStoreX, loadXStoreY, nothing, nothing]
  let four = [storeX, storeY, loadYThenX, loadXThenY]
  let twice = [countX, loadXTwice, nothing, nothing]
  for t in [
      Test(name: "store buffering strict", threads: buffering, count: 2, isStrange: bothZero, orders: strict),
      Test(name: "store buffering fenced", threads: buffering, count: 2, isStrange: bothZero, orders: fenced),
      Test(name: "message passing acquire", threads: passing, count: 2, isStrange: newThenOld, orders: paired),
      Test(name: "message passing fenced", threads: passing, count: 2, isStrange: newThenOld, orders: fenced),
      Test(name: "independent reads strict", threads: four, count: 4, isStrange: disagree, orders: strict),
      Test(name: "independent reads fenced", threads: four, count: 4, isStrange: disagree, orders: fenced),
      Test(name: "reading backwards", threads: twice, count: 2, isStrange: backwards, orders: relaxed),
      Test(name: "lost increment", threads: [increment, increment, increment, nothing], count: 3, isStrange: lost,
           orders: relaxed),
      Test(name: "load buffering", threads: early, count: 2, isStrange: bothOne, orders: relaxed)]:
    echo run(t), " ", t.name

try: main()
except: echo "no thread"
