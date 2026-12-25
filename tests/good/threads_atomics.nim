# A value handed over with release and acquire, and counters without a lock.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  message = 0
  ready = 0
  hits = 0
  workers: array[3, RawThread]

proc receive(arg: pointer) {.nimcall.} =
  while atomicLoad(ready, moAcquire) == 0: cpuRelax()
  for i in 1..100: atomicInc hits, message

proc main {.raises.} =
  for i in 0..<3: create workers[i], receive, nil
  message = 7
  atomicStore ready, 1, moRelease
  for i in 0..<3: join workers[i]
  echo atomicLoad(hits)
  var expected = 2100
  echo atomicCompareExchange(hits, expected, 5), " ", atomicExchange(hits, 6), " ", atomicFetchSub(hits, 2), " ", hits

try: main()
except: echo "no thread"
