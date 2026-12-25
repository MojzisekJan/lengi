# Every thread has its own copy of a thread variable, with its initial value.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]

var
  mine {.threadvar.}: int
  text {.threadvar.}: string
  results: array[3, int]
  workers: array[3, RawThread]

proc work(arg: pointer) {.nimcall.} =
  let n = cast[int](arg)
  for i in 1..10:
    mine = mine + n
    text.add $n
  results[n] = mine * 100 + text.len

proc main {.raises.} =
  mine = 1000
  text = "main"
  for i in 0..<3: create workers[i], work, cast[pointer](i)
  for i in 0..<3: join workers[i]
  for r in results: echo r
  echo mine, " ", text

try: main()
except: echo "no thread"
