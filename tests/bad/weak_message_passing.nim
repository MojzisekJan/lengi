# expect: null-access 16
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  number = 7
  message: nil ptr int
  ready: bool

proc send(arg: pointer) {.nimcall.} =
  atomicStore message, addr number, moRelaxed
  atomicStore ready, true, moRelaxed        # moRelease would be right, together with moAcquire below

proc receive(arg: pointer) {.nimcall.} =
  if atomicLoad(ready, moRelaxed):
    echo cast[ptr int](atomicLoad(message, moRelaxed))[]

proc main {.raises.} =
  for _ in 1..200:
    message = nil
    ready = false
    var a, b: RawThread
    create a, send, nil
    create b, receive, nil
    join a
    join b

try: main()
except: echo "no thread"
