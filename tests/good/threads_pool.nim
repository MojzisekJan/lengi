# Tasks in the thread pool of the standard library.
{.feature: "assumeSync".}
import std / [syncio, threadpool, atomics]

var
  sum = 0
  done = 0

proc task(n: int) {.passive.} =
  atomicInc sum, n
  atomicInc done

initPool(3)
for i in 1..200: spawn task(i)
while atomicLoad(done) < 200: discard poolHelp()
shutdownPool()
echo atomicLoad(sum)
