var total = 0
proc work(n: int) {.thread.} =
  for i in 1 .. n: total += i
var ts: array[2, Thread[int]]
for i in 0 .. 1: createThread(ts[i], work, 10)
joinThreads ts
echo total
