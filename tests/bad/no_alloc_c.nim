# expect: no-alloc 9
# A C function that allocates, called in a thread below a proc with the pragma. The pragma is declared in another module.
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
import modules / no_alloc_lib

proc duplicate(s: cstring): cstring {.importc: "strdup", header: "<string.h>".}

proc label(n: int): cstring {.noinline.} = duplicate(cstring"sample")

proc work(arg: pointer) {.nimcall.} = echo fill(label)

var worker: RawThread
try: create worker, work, nil
except: quit 1
join worker
