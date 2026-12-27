# `ready` is stored before the message, so a reader can come between the two. Two more threads only make noise.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  number = 7
  message: nil ptr int
  ready, noise: int

proc send(arg: pointer) {.nimcall.} =
  atomicStore ready, 1
  atomicStore message, addr number

proc receive(arg: pointer) {.nimcall.} =
  if atomicLoad(ready) == 1:
    echo cast[ptr int](atomicLoad(message))[]

proc count(arg: pointer) {.nimcall.} =
  for _ in 1..200: discard atomicFetchAdd(noise, 1)

proc main() {.raises.} =
  var a, b, c, d: RawThread
  create c, count, nil
  create a, send, nil
  create d, count, nil
  create b, receive, nil
  join a
  join b
  join c
  join d

try: main()
except: echo "no thread"
