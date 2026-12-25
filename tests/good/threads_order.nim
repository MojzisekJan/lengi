# Many ways to order accesses that need no lock: join, a release fence, an update chain, neighbours in one word.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  data: array[8, uint8]
  message = 0
  ready = 0
  left = 3
  results: array[3, int]
  sum = 0
  workers: array[3, RawThread]

proc neighbour(arg: pointer) {.nimcall.} =
  let n = cast[int](arg)
  for i in 1..20: data[n] = data[n] + uint8(n + 1)

proc receive(arg: pointer) {.nimcall.} =
  while atomicLoad(ready, moRelaxed) == 0: cpuRelax()
  atomicFence moAcquire
  results[cast[int](arg)] = message

proc last(arg: pointer) {.nimcall.} =
  let n = cast[int](arg)
  results[n] = n + 1
  # the one that brings it to zero has seen the work of all others
  if atomicFetchSub(left, 1, moAcquireRelease) == 1:
    sum = results[0] + results[1] + results[2]

proc main {.raises.} =
  for i in 0..2: create workers[i], neighbour, cast[pointer](i)
  for i in 0..2: join workers[i]
  echo data[0], " ", data[1], " ", data[2]
  for i in 0..2: create workers[i], receive, cast[pointer](i)
  message = 9
  atomicFence moRelease
  atomicStore ready, 1, moRelaxed
  for i in 0..2: join workers[i]
  echo results[0] + results[1] + results[2]
  for i in 0..2: create workers[i], last, cast[pointer](i)
  for i in 0..2: join workers[i]
  echo sum

try: main()
except: echo "no thread"
