# Two producers and two consumers with a condition variable. The queue is a seq, so memory moves between threads.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  guard: Lock
  filled: Cond
  queue: seq[string] = @[]
  closed = false
  length = 0
  producers, consumers: array[2, RawThread]

proc produce(arg: pointer) {.nimcall.} =
  for i in 0..<20:
    acquire guard
    queue.add "a rather long message number " & $(i + 10)
    signal filled
    release guard

proc consume(arg: pointer) {.nimcall.} =
  while true:
    acquire guard
    while queue.len == 0 and not closed: wait filled, guard
    if queue.len == 0:
      release guard
      return
    let s = queue.pop()
    length = length + s.len
    release guard

proc main {.raises.} =
  initLock guard
  initCond filled
  for i in 0..<2: create consumers[i], consume, nil
  for i in 0..<2: create producers[i], produce, nil
  for i in 0..<2: join producers[i]
  acquire guard
  closed = true
  broadcast filled
  release guard
  for i in 0..<2: join consumers[i]
  echo length, " ", queue.len

try: main()
except: echo "no thread"
