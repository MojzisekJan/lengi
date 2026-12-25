# system starts a real shell. Another thread goes on meanwhile.
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

proc system(command: nil cstring): cint {.importc: "system", header: "<stdlib.h>".}
proc usleep(n: cuint): cint {.importc, header: "<unistd.h>".}
proc sleep(n: cuint): cuint {.importc, header: "<unistd.h>".}

var ready: int

proc work(arg: pointer) {.nimcall.} =
  discard usleep(1000)
  atomicStore ready, 1

proc main {.raises.} =
  echo system(nil) != 0
  flushFile stdout
  echo system(cstring"echo from the shell"), " ", system(cstring"exit 3"), " ", system(cstring"kill -9 $$")
  var worker: RawThread
  create worker, work, nil
  echo system(cstring"sleep 0.2"), " ", atomicLoad(ready)
  join worker
  echo sleep(0), " ", usleep(10)

try: main()
except: echo "no thread"
